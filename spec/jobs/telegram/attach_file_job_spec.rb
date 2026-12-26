require 'rails_helper'

RSpec.describe Telegram::AttachFileJob do
  let(:channel) { create(:channel_telegram, bot_token: '111:secret') }
  let(:conversation) { create(:conversation, inbox: channel.inbox, account: channel.account) }
  let(:message) do
    create(:message, message_type: :incoming, conversation: conversation, inbox: channel.inbox, account: channel.account, content: nil)
  end
  let(:file) { { 'file_id' => 'abc', 'file_name' => 'appeal.mov', 'file_size' => 50.megabytes, 'type' => 'video' } }
  let(:attachment) do
    message.attachments.create!(account_id: message.account_id, file_type: :fallback, fallback_title: 'Receiving', meta: { telegram_file: file })
  end
  let(:files_dir) { Dir.mktmpdir }
  let(:bot_dir) { File.join(files_dir, '111:secret', 'videos') }
  let(:file_path) { File.join(bot_dir, 'file_0.mov') }
  let(:response) { { status: 200, body: { ok: true, result: { file_path: file_path } }.to_json } }
  let(:max_size) { '500' }

  before do
    channel.use_local_bot_api!(true)
    FileUtils.mkdir_p(bot_dir)
    FileUtils.cp('spec/assets/sample.mov', file_path)
    stub_request(:get, 'http://bot-api:8081/bot111:secret/getFile?file_id=abc').to_return(headers: { content_type: 'application/json' }, **response)
  end

  after { FileUtils.remove_entry(files_dir) }

  around do |example|
    ClimateControl.modify(TELEGRAM_API_BASE_URL: 'http://bot-api:8081') { example.run }
  end

  def run_job
    with_modified_env(TELEGRAM_FILES_DIR: files_dir, TELEGRAM_MAX_FILE_SIZE_MB: max_size) do
      perform_enqueued_jobs(only: described_class) { described_class.perform_later(attachment) }
    end
    attachment.reload
  end

  # Runs the block at the moment the download finishes.
  def during_download
    allow(Telegram::FileFetchService).to receive(:new).and_wrap_original do |original, *args, **options|
      yield
      original.call(*args, **options)
    end
  end

  it 'replaces the placeholder with the file and announces the update' do
    attachment
    allow(Rails.configuration.dispatcher).to receive(:dispatch)
    run_job

    expect(attachment).to have_attributes(file_type: 'video', fallback_title: nil, extension: 'mov',
                                          meta: { 'telegram_source' => include('file_id' => 'abc') })
    expect(attachment.file.filename.to_s).to eq('appeal.mov')
    expect(attachment.file.download).to eq(File.binread('spec/assets/sample.mov'))
    expect(Rails.configuration.dispatcher).to have_received(:dispatch).with('message.updated', anything, hash_including(message: message))
  end

  it 'shows the recovery job that it is working' do
    attachment.update_columns(updated_at: 1.hour.ago) # rubocop:disable Rails/SkipsModelValidations
    touched = nil
    during_download { touched = Attachment.find(attachment.id).updated_at }
    run_job
    expect(touched).to be_within(1.minute).of(Time.current)
    expect(attachment.file.blob).to be_analyzed
  end

  it 'does nothing when the file is already attached' do
    run_job
    expect { run_job }.not_to(change { attachment.file.blob.id })
  end

  context 'when the server keeps failing' do
    let(:response) { { status: 400, body: { ok: false }.to_json } }

    it 'retries, then says the file could not be received' do
      run_job
      expect(a_request(:get, /getFile/)).to have_been_made.times(6)
      expect(attachment.file_type).to eq('fallback')
      expect(attachment.fallback_title).to include('Video (50 MB) could not be received from Telegram')
    end
  end

  context 'when the path is outside the bot folder' do
    let(:file_path) { File.join(files_dir, 'other-bot.mov') }

    it 'refuses to read it' do
      run_job
      expect(attachment.file).not_to be_attached
      expect(attachment.fallback_title).to include('could not be received')
    end
  end

  context 'when a link inside the bot folder leads outside it' do
    before do
      outside = File.join(files_dir, 'outside.mov')
      FileUtils.mv(file_path, outside)
      File.symlink(outside, file_path)
    end

    it 'refuses to read it' do
      run_job
      expect(attachment.file).not_to be_attached
    end
  end

  context 'when the file turns out to be over the limit' do
    let(:max_size) { '0' }

    it 'does not store it' do
      expect { run_job }.not_to change(ActiveStorage::Blob, :count)
      expect(attachment.fallback_title).to include('over the 0 MB limit')
      expect(message.conversation.messages.template.sole.content).to include('Please reduce its size')
    end
  end

  context 'when the message is deleted during the download' do
    it 'leaves no file behind and does not retry' do
      attachment
      during_download { Attachment.where(id: attachment.id).delete_all }
      with_modified_env(TELEGRAM_FILES_DIR: files_dir) { perform_enqueued_jobs(only: described_class) { described_class.perform_later(attachment) } }

      expect(ActiveStorage::Blob.count).to eq(0)
      expect(ActiveStorage::Attachment.count).to eq(0)
      expect(a_request(:get, /getFile/)).to have_been_made.once
    end
  end

  context 'when another job finishes first' do
    it 'keeps the first result and purges its own copy' do
      attachment
      during_download { Attachment.find(attachment.id).update!(meta: {}, fallback_title: 'first') }
      run_job
      expect(attachment.fallback_title).to eq('first')
      expect(ActiveStorage::Blob.count).to eq(0)
    end

    it 'does not download while the other one holds the lock' do
      allow(Redis::LockManager).to receive(:new).and_return(instance_double(Redis::LockManager, lock: false))
      run_job
      expect(a_request(:get, /getFile/)).not_to have_been_made
    end
  end

  context 'when Sidekiq shuts down during the download' do
    it 'releases the lock, so the job can run again after the restart' do
      attachment
      calls = 0
      during_download { raise Interrupt if (calls += 1) == 1 }
      expect { with_modified_env(TELEGRAM_FILES_DIR: files_dir) { described_class.perform_now(attachment) } }.to raise_error(Interrupt)

      run_job
      expect(attachment.file).to be_attached
    end
  end

  context 'when the bot is on the cloud server' do
    let(:file) { { 'file_id' => 'abc', 'file_name' => 'photo.png', 'file_size' => 1000, 'type' => 'image' } }

    it 'downloads the file from there' do
      channel.use_local_bot_api!(false)
      stub_request(:get, 'https://api.telegram.org/bot111:secret/getFile?file_id=abc')
        .to_return(headers: { content_type: 'application/json' }, body: { result: { file_path: 'photos/1.png' } }.to_json)
      stub_request(:get, 'https://api.telegram.org/file/bot111:secret/photos/1.png').to_return(body: File.binread('spec/assets/sample.png'))
      run_job
      expect(attachment.file_type).to eq('image')
      expect(attachment.file.download).to eq(File.binread('spec/assets/sample.png'))
    end
  end

  context 'when the storage fails' do
    before do
      allow(ActiveStorage::Blob.service).to receive(:upload).and_raise(Errno::ENOSPC, '/var/lib/telegram-bot-api/111:secret/videos/file_0.mov')
      allow(Rails.logger).to receive(:error)
    end

    it 'purges every partial copy, reports the failure and keeps the token out of the error' do
      run_job
      expect(ActiveStorage::Blob.count).to eq(0)
      expect(attachment).to have_attributes(file_type: 'fallback', fallback_title: include('could not be received'))
      expect(Rails.logger).to have_received(:error).with(include('Errno::ENOSPC')).at_least(:once)
      expect(Rails.logger).not_to have_received(:error).with(include('secret'))
    end
  end

  context 'when the update cannot be announced' do
    it 'keeps the file' do
      attachment
      allow(Rails.configuration.dispatcher).to receive(:dispatch).and_raise(Redis::CannotConnectError)
      run_job
      expect(attachment.file).to be_attached
      expect(a_request(:get, /getFile/)).to have_been_made.once
    end
  end

  context 'when the server points at the session file of the bot' do
    let(:file_path) { File.join(files_dir, '111:secret', 'td.binlog') }

    it 'refuses to read it' do
      run_job
      expect(attachment.file).not_to be_attached
    end
  end
end
