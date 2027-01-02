require 'rails_helper'

describe Bale::IncomingMessageService do
  let!(:channel) { create(:channel_bale, bot_token: '1:secret') }
  let(:inbox) { channel.inbox }
  let(:message_params) do
    {
      'message_id' => 7,
      'from' => { 'id' => 23, 'is_bot' => false, 'first_name' => 'Sara', 'last_name' => 'Karimi', 'username' => 'sara' },
      'chat' => { 'id' => 23, 'type' => 'private' },
      'date' => 1_631_132_077
    }
  end

  def receive(extra)
    described_class.new(inbox: inbox, params: { 'update_id' => 1, 'message' => message_params.merge(extra) }.with_indifferent_access).perform
  end

  def stub_file(path, asset, content_type)
    stub_request(:post, 'https://tapi.bale.ai/bot1:secret/getFile')
      .to_return(body: { ok: true, result: { file_path: path } }.to_json, headers: { content_type: 'application/json' })
    stub_request(:get, "https://tapi.bale.ai/file/bot1:secret/#{path}")
      .to_return(body: File.read("spec/assets/#{asset}"), headers: { content_type: content_type })
  end

  it 'creates the contact, conversation and message' do
    receive('text' => 'سلام')

    message = inbox.messages.last
    expect(message).to have_attributes(content: 'سلام', message_type: 'incoming', source_id: '7')
    expect(message.conversation.additional_attributes['chat_id']).to eq(23)
    expect(message.sender.name).to eq('Sara Karimi')
  end

  it 'never stores the Bale user as a Telegram one' do
    receive('text' => 'hi')

    attributes = inbox.contacts.last.additional_attributes
    expect(attributes).to include('social_bale_user_id' => 23, 'social_bale_user_name' => 'sara')
    expect(attributes.keys.grep(/telegram|\Ausername\z/)).to be_empty
  end

  it 'ignores groups' do
    expect { receive('text' => 'hi', 'chat' => { 'id' => -5, 'type' => 'group' }) }.not_to change(Message, :count)
  end

  it 'attaches a photo' do
    stub_file('photo.png', 'sample.png', 'image/png')
    receive('photo' => [{ 'file_id' => 'small' }, { 'file_id' => 'big', 'file_size' => 100 }], 'caption' => 'رسید')

    expect(inbox.messages.last.content).to eq('رسید')
    expect(inbox.messages.last.attachments.first).to have_attributes(file_type: 'image')
    expect(inbox.messages.last.attachments.first.file).to be_attached
  end

  it 'attaches the thumbnail of a sticker' do
    stub_file('sticker.png', 'sample.png', 'image/png')
    receive('sticker' => { 'file_id' => 'sticker', 'thumbnail' => { 'file_id' => 'thumb' } })

    expect(inbox.messages.last.attachments.first.file_type).to eq('image')
  end

  it 'asks for a smaller file above 20 MB' do
    receive('video' => { 'file_id' => 'video', 'file_size' => 21.megabytes })

    expect(inbox.messages.incoming.last.attachments.first.fallback_title).to include('20 MB')
    expect(inbox.messages.template.count).to eq(1)
  end

  it 'names Bale when a file will be fetched later' do
    stub_request(:post, 'https://tapi.bale.ai/bot1:secret/getFile').to_return(status: 500, body: '')
    receive('document' => { 'file_id' => 'doc', 'mime_type' => 'application/pdf', 'file_size' => 10 })

    expect(inbox.messages.last.attachments.first.fallback_title).to include('from Bale')
    expect(Telegram::AttachFileJob).to have_been_enqueued
  end
end
