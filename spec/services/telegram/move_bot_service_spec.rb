require 'rails_helper'

RSpec.describe Telegram::MoveBotService do
  let(:channel) { create(:channel_telegram, bot_token: '111:secret') }
  let(:cloud) { 'https://api.telegram.org' }
  let(:local) { 'http://bot-api:8081' }
  let(:calls) { [] }
  let(:pending) { 0 }

  around { |example| with_modified_env(TELEGRAM_API_BASE_URL: local, FRONTEND_URL: 'https://chat.test') { example.run } }

  before do
    stub_request(:get, %r{\A(#{cloud}|#{local})/?\z}).to_return(status: 404)
    [cloud, local].each do |server|
      stub_request(:post, %r{\A#{server}/bot111:secret/}).to_return do |request|
        name = request.uri.path.split('/').last
        calls << [server, name, channel.local_bot_api?]
        { headers: { content_type: 'application/json' }, body: { ok: true, result: { pending_update_count: pending } }.to_json }
      end
    end
  end

  def move(target, **)
    described_class.new(channel: channel, target: target, wait: 0, **).perform
  end

  it 'moves to our server without calling it before the cloud logout' do
    move('local')
    expect(calls).to eq([[cloud, 'getWebhookInfo', false], [cloud, 'logOut', false], [local, 'setWebhook', true]])
    expect(a_request(:post, "#{local}/bot111:secret/setWebhook").with(body: { url: 'https://chat.test/webhooks/telegram/111:secret' }))
      .to have_been_made
  end

  it 'moves back, switching all callers away before the local logout' do
    channel.use_local_bot_api!(true)
    move('cloud')
    expect(calls).to eq([[local, 'getWebhookInfo', true], [local, 'logOut', false], [cloud, 'setWebhook', false]])
  end

  it 'repeats the webhook call while the server refuses the bot' do
    stub_request(:post, "#{local}/bot111:secret/setWebhook")
      .to_return({ status: 500, headers: { content_type: 'application/json' }, body: { ok: false }.to_json },
                 { headers: { content_type: 'application/json' }, body: { ok: true }.to_json })
    move('local')
    expect(a_request(:post, "#{local}/bot111:secret/setWebhook")).to have_been_made.twice
  end

  it 'continues with the webhook when an earlier run stopped there' do
    stub_const("#{described_class}::WEBHOOK_DEADLINE", -1.second)
    broken = stub_request(:post, "#{local}/bot111:secret/setWebhook").to_timeout
    expect { move('local') }.to raise_error(described_class::Error, /WEBHOOK NOT SET/)

    remove_request_stub(broken)
    calls.clear
    move('local')
    expect(calls).to eq([[local, 'setWebhook', true]])
  end

  it 'logs out of our server when an earlier move back stopped before that' do
    channel.use_local_bot_api!(false)
    move('cloud')
    expect(calls).to eq([[local, 'logOut', false], [cloud, 'setWebhook', false]])
  end

  it 'continues when our server says the bot is already logged out, and stops on other errors' do
    answer = { headers: { content_type: 'application/json' }, status: 400 }
    stub_request(:post, "#{local}/bot111:secret/logOut")
      .to_return(answer.merge(body: { ok: false, description: 'Logged out' }.to_json),
                 answer.merge(body: { ok: false, description: 'Internal' }.to_json))
    move('cloud')
    expect(calls).to eq([[cloud, 'setWebhook', false]])
    expect { move('cloud') }.to raise_error(described_class::Error, /Internal/)
  end

  it 'moves to the cloud without our server only when forced' do
    channel.use_local_bot_api!(true)
    stub_request(:post, %r{\A#{local}/}).to_raise(Errno::ECONNREFUSED)
    expect { move('cloud') }.to raise_error(described_class::Error, /does not answer/)
    expect(channel.local_bot_api?).to be(true)

    move('cloud', force: true)
    expect(calls).to eq([[cloud, 'setWebhook', false]])
    expect { move('local', force: true) }.to raise_error(described_class::Error, /Only a move to the cloud/)
  end

  it 'puts the setting back when the local logout fails' do
    channel.use_local_bot_api!(true)
    stub_request(:post, "#{local}/bot111:secret/logOut").to_timeout
    expect { move('cloud') }.to raise_error(described_class::Error, /Logout failed/)
    expect(channel.local_bot_api?).to be(true)
  end

  it 'changes nothing when our server is down, and does not show the token' do
    stub_request(:get, %r{\A#{local}/?\z}).to_raise(Errno::ECONNREFUSED)
    expect { move('local') }.to raise_error(described_class::Error) { |error| expect(error.message).not_to include('secret') }
    expect(calls).to be_empty
    expect(channel.local_bot_api?).to be(false)
  end

  context 'with updates still waiting' do
    let(:pending) { 3 }

    it 'changes nothing' do
      expect { move('local') }.to raise_error(described_class::Error, /3 updates/)
      expect(calls.pluck(1)).to eq(['getWebhookInfo'])
    end
  end
end
