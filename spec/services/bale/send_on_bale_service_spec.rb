require 'rails_helper'

describe Bale::SendOnBaleService do
  let(:channel) { create(:channel_bale, bot_token: '1:secret') }
  let(:conversation) { create(:conversation, inbox: channel.inbox, additional_attributes: { 'chat_id' => 23 }) }
  let(:api) { 'https://tapi.bale.ai/bot1:secret' }

  def stub_bale(method, body = { ok: true, result: { message_id: 99 } }, status: 200)
    stub_request(:post, "#{api}/#{method}").to_return(status: status, body: body.to_json)
  end

  def attach(message, asset, type, content_type)
    attachment = message.attachments.new(account_id: message.account_id, file_type: type)
    attachment.file.attach(io: Rails.root.join("spec/assets/#{asset}").open, filename: asset, content_type: content_type)
    message.save!
  end

  it 'sends Markdown text and stores the message id' do
    request = stub_bale('sendMessage').with(body: hash_including('chat_id' => '23', 'text' => 'سلام *دوست* من'))
    message = create(:message, message_type: :outgoing, content: 'سلام **دوست** من', conversation: conversation)

    described_class.new(message: message).perform

    expect(request).to have_been_requested.once
    expect(message.reload.source_id).to eq('99')
  end

  it 'marks the message as failed when Bale refuses it' do
    stub_bale('sendMessage', { ok: false, error_code: 403, description: 'Forbidden' }, status: 403)
    message = create(:message, message_type: :outgoing, content: 'hi', conversation: conversation)

    described_class.new(message: message).perform

    expect(message.reload).to have_attributes(status: 'failed', external_error: '403, Forbidden', source_id: nil)
  end

  it 'sends choices as buttons' do
    message = create(:message, message_type: :outgoing, content: 'pick', content_type: 'input_select', conversation: conversation,
                               content_attributes: { 'items' => [{ 'title' => 'One', 'value' => '1' }] })
    markup = { inline_keyboard: [[{ text: 'One', callback_data: '1' }]] }.to_json
    request = stub_bale('sendMessage').with(body: hash_including('reply_markup' => markup))

    described_class.new(message: message).perform

    expect(request).to have_been_requested.once
  end

  it 'uploads each attachment with its own method' do
    photo = stub_bale('sendPhoto')
    document = stub_bale('sendDocument', { ok: true, result: { message_id: 100 } })
    message = create(:message, message_type: :outgoing, content: nil, conversation: conversation)
    attach(message, 'sample.png', :image, 'image/png')
    attach(message, 'sample.pdf', :file, 'application/pdf')

    described_class.new(message: message).perform

    expect(photo).to have_been_requested.once
    expect(document).to have_been_requested.once
    expect(message.reload.source_id).to eq('100')
  end

  it 'fails without naming the token when the upload breaks' do
    stub_request(:post, "#{api}/sendDocument").to_raise(URI::InvalidURIError.new("#{api}/sendDocument"))
    message = create(:message, message_type: :outgoing, content: nil, conversation: conversation)
    attach(message, 'sample.pdf', :file, 'application/pdf')

    described_class.new(message: message).perform

    expect(message.reload).to be_failed
    expect(message.external_error).not_to include('secret')
  end

  it 'refuses a file over the limit without uploading it' do
    stub_const('Bale::SendAttachmentsService::MAX_FILE_SIZE', 1)
    message = create(:message, message_type: :outgoing, content: nil, conversation: conversation)
    attach(message, 'sample.pdf', :file, 'application/pdf')

    described_class.new(message: message).perform

    expect(message.reload).to be_failed
    expect(a_request(:post, /tapi.bale.ai/)).not_to have_been_made
  end

  it 'sends only the rest when a half delivered message is retried' do
    text = stub_bale('sendMessage')
    photo = stub_bale('sendPhoto')
    document = stub_request(:post, "#{api}/sendDocument").to_return(
      { status: 500, body: '' }, { status: 200, body: { ok: true, result: { message_id: 101 } }.to_json }
    )
    message = create(:message, message_type: :outgoing, content: 'hi', conversation: conversation)
    attach(message, 'sample.png', :image, 'image/png')
    attach(message, 'sample.pdf', :file, 'application/pdf')

    described_class.new(message: message).perform
    expect(message.reload).to be_failed

    message.update!(status: :sent, content_attributes: {})
    described_class.new(message: Message.find(message.id)).perform

    expect(text).to have_been_requested.once
    expect(photo).to have_been_requested.once
    expect(document).to have_been_requested.twice
    expect(message.reload).to have_attributes(status: 'sent', source_id: '101')
  end

  it 'fails visibly when an attachment has no file' do
    message = create(:message, message_type: :outgoing, content: 'hi', conversation: conversation)
    message.attachments.create!(account_id: message.account_id, file_type: :fallback)

    described_class.new(message: message).perform

    expect(message.reload).to be_failed
    expect(a_request(:post, /tapi.bale.ai/)).not_to have_been_made
  end
end
