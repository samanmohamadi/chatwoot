require 'rails_helper'

RSpec.describe 'Webhooks::BaleController', type: :request do
  let(:update) { { 'update_id' => 1, 'message' => { 'text' => 'hello' } } }

  it 'enqueues the update for the channel of the token, without the token' do
    channel = create(:channel_bale)

    expect { post "/webhooks/bale/#{channel.webhook_token}", params: update, as: :json }
      .to have_enqueued_job(Webhooks::BaleEventsJob).with(channel.id, update)
    expect(response).to have_http_status(:ok)
  end

  it 'ignores an unknown token' do
    expect { post '/webhooks/bale/unknown', params: update, as: :json }.not_to have_enqueued_job(Webhooks::BaleEventsJob)
    expect(response).to have_http_status(:ok)
  end
end
