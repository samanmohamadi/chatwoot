require 'rails_helper'

RSpec.describe Telegram::ExpireVideosJob, type: :request do
  let(:channel) { create(:channel_telegram, bot_token: '111:secret') }
  let(:message) { create(:message, inbox: channel.inbox, account: channel.account, conversation: create(:conversation, inbox: channel.inbox)) }

  def received(days_ago, file_type: :video, source: true)
    details = { file_id: 'abc', file_name: 'a.mov', file_size: 50.megabytes, type: file_type.to_s, received_at: days_ago.days.ago.utc.iso8601 }
    message.attachments.create!(account_id: message.account_id, file_type: file_type, meta: source ? { telegram_source: details } : {},
                                file: { io: File.open('spec/assets/sample.mov'), filename: 'a.mov', content_type: 'video/quicktime' })
  end

  def expire(days = '30')
    with_modified_env(TELEGRAM_VIDEO_RETENTION_DAYS: days, FRONTEND_URL: '') { described_class.perform_now }
  end

  it 'deletes old videos only, and says so' do
    old = received(31)
    kept = [received(29), received(31, file_type: :file), received(31, source: false)]
    blob = old.file.blob
    expire

    old = Attachment.find(old.id)
    expect(old.file).not_to be_attached
    expect(ActiveStorage::Blob.service.exist?(blob.key)).to be(false)
    expect(old).to have_attributes(file_type: 'fallback', fallback_title: include('Video (50 MB) was deleted after 30 days'))
    expect(kept.map { |attachment| Attachment.find(attachment.id).file.attached? }).to all(be(true))
  end

  it 'keeps everything when no period is set' do
    old = received(400)
    expire('')
    expect(Attachment.find(old.id).file).to be_attached
  end

  it 'downloads the video again from its link, once, and keeps it for another period' do
    old = received(31)
    expire
    link = Attachment.find(old.id).external_url

    expect { 2.times { get link } }.to have_enqueued_job(Telegram::AttachFileJob).once
    expect(response.body).to include('The download has started')
    expect(Attachment.find(old.id)).to have_attributes(external_url: nil, fallback_title: start_with('Receiving Video'))

    fetched = Telegram::FileFetchService::Fetched.new(io: File.open('spec/assets/sample.mov'), filename: 'a.mov', content_type: 'video/quicktime')
    allow(Telegram::FileFetchService).to receive(:new).and_return(instance_double(Telegram::FileFetchService, perform: fetched))
    Telegram::AttachFileJob.perform_now(Attachment.find(old.id))
    expire
    expect(Attachment.find(old.id)).to have_attributes(file_type: 'video', external_url: nil, fallback_title: nil)
    expect(Attachment.find(old.id).file).to be_attached
  end

  it 'refuses a link that was not signed for this' do
    get "/telegram_files/#{received(31).signed_id}"
    expect(response).to have_http_status(:not_found)
  end
end
