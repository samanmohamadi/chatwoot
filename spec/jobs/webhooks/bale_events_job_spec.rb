require 'rails_helper'

RSpec.describe Webhooks::BaleEventsJob do
  let!(:channel) { create(:channel_bale, bot_token: '1:secret') }
  let(:person) { { 'id' => 23, 'first_name' => 'Sara' } }
  let(:chat) { { 'id' => 23, 'type' => 'private' } }

  def text_update(key, text)
    { 'update_id' => 1, key => { 'message_id' => 7, 'from' => person, 'chat' => chat, 'text' => text } }
  end

  it 'receives a message and its later edit' do
    described_class.perform_now(channel.id, text_update('message', 'first'))
    described_class.perform_now(channel.id, text_update('edited_message', 'second'))

    expect(channel.inbox.messages.pluck(:content)).to eq(['second'])
  end

  it 'answers a pressed button and stores the choice' do
    answer = stub_request(:post, 'https://tapi.bale.ai/bot1:secret/answerCallbackQuery')
             .with(body: hash_including('callback_query_id' => '9')).to_return(body: { ok: true, result: true }.to_json)
    query = { 'id' => '9', 'from' => person, 'data' => 'yes', 'message' => { 'message_id' => 8, 'chat' => chat } }
    update = { 'update_id' => 2, 'callback_query' => query }

    described_class.perform_now(channel.id, update)

    expect(answer).to have_been_requested.once
    expect(channel.inbox.messages.last.content).to eq('yes')
  end

  it 'ignores an unknown channel, a suspended account and other updates' do
    described_class.perform_now(0, text_update('message', 'hi'))
    described_class.perform_now(channel.id, { 'update_id' => 3, 'pre_checkout_query' => {} })
    channel.account.suspended!
    described_class.perform_now(channel.id, text_update('message', 'hi'))

    expect(Message.count).to eq(0)
  end
end
