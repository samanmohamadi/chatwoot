require 'rails_helper'

RSpec.describe Channel::Bale do
  let(:account) { create(:account) }
  let(:api) { 'https://tapi.bale.ai/bot1:secret' }

  def stub_bale(method, body, status: 200)
    stub_request(:post, "#{api}/#{method}").to_return(status: status, body: body.to_json, headers: { content_type: 'application/json' })
  end

  describe 'creating a channel' do
    it 'stores the bot name and registers a webhook URL without the bot token' do
      stub_bale('getMe', { ok: true, result: { username: 'my_bot' } })
      webhook = stub_bale('setWebhook', { ok: true, result: true })

      channel = described_class.create!(account: account, bot_token: '1:secret')

      expect(channel.bot_name).to eq('my_bot')
      expect(channel.webhook_url).to end_with("/webhooks/bale/#{channel.webhook_token}")
      expect(channel.webhook_url).not_to include('secret')
      expect(webhook.with { |request| CGI.unescape(request.body).include?(channel.webhook_url) }).to have_been_requested.once
    end

    it 'refuses a token Bale does not know' do
      stub_bale('getMe', { ok: false, error_code: 401, description: 'Unauthorized' }, status: 401)

      expect { described_class.create!(account: account, bot_token: '1:secret') }.to raise_error(ActiveRecord::RecordInvalid, /invalid/)
    end

    it 'does not keep a channel whose webhook could not be set' do
      stub_bale('getMe', { ok: true, result: { username: 'my_bot' } })
      stub_bale('setWebhook', { ok: false, error_code: 400, description: 'Bad Request' }, status: 400)

      expect { described_class.create!(account: account, bot_token: '1:secret') }.to raise_error(ActiveRecord::RecordInvalid, /webhook/)
      expect(described_class.count).to eq(0)
    end
  end

  describe 'updating a channel' do
    let(:channel) { described_class.find(create(:channel_bale, bot_token: '1:old').id) }

    it 'connects a new token of the same bot with a new webhook URL' do
      stub_bale('getMe', { ok: true, result: { username: 'new_bot' } })
      webhook = stub_bale('setWebhook', { ok: true, result: true })

      expect { channel.update!(bot_token: ' 1:secret ') }.to(change(channel, :webhook_url))
      expect(channel.bot_token).to eq('1:secret')
      expect(a_request(:post, /deleteWebhook/)).not_to have_been_made
      expect(channel.reload.bot_name).to eq('new_bot')
      expect(webhook).to have_been_requested.once
    end

    it 'disconnects the previous bot when another one takes its place' do
      channel.update_columns(bot_token: '2:old') # rubocop:disable Rails/SkipsModelValidations
      stub_bale('getMe', { ok: true, result: { username: 'new_bot' } })
      stub_bale('setWebhook', { ok: true, result: true })
      removed = stub_request(:post, 'https://tapi.bale.ai/bot2:old/deleteWebhook').to_return(body: { ok: true, result: true }.to_json)
      channel.reload.update!(bot_token: '1:secret')

      expect(removed).to have_been_requested.once
    end

    it 'disconnects the bot when the channel is deleted, also when Bale does not answer' do
      removed = stub_request(:post, 'https://tapi.bale.ai/bot1:old/deleteWebhook').to_timeout
      channel.destroy!

      expect(removed).to have_been_requested.once
      expect(described_class.exists?(channel.id)).to be(false)
    end

    it 'keeps the old token when the new one is refused' do
      stub_bale('getMe', { ok: false, error_code: 401, description: 'Unauthorized' }, status: 401)

      expect { channel.update!(bot_token: '1:secret') }.to raise_error(ActiveRecord::RecordInvalid)
      expect(channel.reload.bot_token).to eq('1:old')
    end

    it 'does not call Bale for other changes' do
      channel.update!(bot_name: 'renamed')

      expect(a_request(:any, /tapi.bale.ai/)).not_to have_been_made
    end
  end

  describe '#api_request' do
    let(:channel) { create(:channel_bale, bot_token: '1:secret') }

    it 'returns an error without the token when Bale cannot be reached' do
      stub_request(:post, "#{api}/getMe").to_raise(SocketError.new("failed: #{api}/getMe"))

      response = channel.api_request('getMe')

      expect(response['ok']).to be(false)
      expect(response.to_s).not_to include('secret')
    end

    it 'returns an error when the answer is not JSON' do
      stub_request(:post, "#{api}/getMe").to_return(status: 502, body: '<html></html>')

      expect(channel.api_request('getMe')).to include('ok' => false, 'error_code' => 502)
    end
  end
end
