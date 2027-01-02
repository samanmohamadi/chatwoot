class Webhooks::BaleController < ActionController::API
  def process_payload
    # The id, not the token, goes into the job: job arguments are logged.
    channel_id = Channel::Bale.where(webhook_token: params[:webhook_token]).pick(:id)
    Webhooks::BaleEventsJob.perform_later(channel_id, request.request_parameters.except('bale')) if channel_id
    head :ok
  end
end
