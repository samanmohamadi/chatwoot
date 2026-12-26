# Moves one bot between Telegram's cloud server and our own Bot API server, and sets its webhook there.
# The switch is a database setting read on every call, so running processes follow it at once.
class Telegram::MoveBotService
  class Error < StandardError; end

  TARGETS = %w[local cloud].freeze
  # Telegram refuses a bot on the cloud server for 10 minutes after it logged out there.
  WEBHOOK_DEADLINE = 12.minutes

  # `force` is for a move to the cloud when our own server is broken: it does not need an answer from it.
  pattr_initialize [:channel!, :target!, { wait: 5, force: false }]

  def perform
    check!
    already_there? ? finish_earlier_move : move
    set_webhook
  end

  private

  def move
    check_nothing_pending unless force
    target == 'local' ? move_to_local : move_to_cloud
  end

  # An earlier run failed after the switch. On the way to our server the logout came first. On the way
  # back it may be missing. Our server refuses a second one with "Logged out", which is what we want.
  def finish_earlier_move
    logout!(local_url) if target == 'cloud' && !force
  rescue Error => e
    raise unless e.message.match?(/logged out/i)
  end

  def local_url
    "#{ENV.fetch('TELEGRAM_API_BASE_URL').chomp('/')}/bot#{channel.bot_token}"
  end

  def already_there?
    channel.local_bot_api? == (target == 'local')
  end

  # Everything that can fail is checked before the logout, which cannot be undone at once.
  def check!
    raise Error, 'The target must be local or cloud' unless TARGETS.include?(target)
    raise Error, 'TELEGRAM_API_BASE_URL is not set' if ENV['TELEGRAM_API_BASE_URL'].blank?
    raise Error, 'Only a move to the cloud can be forced' if force && target != 'cloud'

    check_target_reachable
  end

  # Without a bot token: a call with one would log the bot in on our own server.
  def check_target_reachable
    HTTParty.get(target == 'local' ? ENV.fetch('TELEGRAM_API_BASE_URL') : Channel::Telegram::CLOUD_API_BASE_URL, timeout: 10)
  rescue StandardError => e
    raise Error, "The #{target} server cannot be reached: #{e.class}. Nothing was changed", cause: nil
  end

  def check_nothing_pending
    info = call('getWebhookInfo')
    raise Error, "The bot does not answer: #{info['description']}. Nothing was changed" unless info['ok']

    pending = info.dig('result', 'pending_update_count').to_i
    raise Error, "#{pending} updates are still waiting. Try again in a moment. Nothing was changed" if pending.positive?
  end

  # Any call to our own server logs the bot in there, so it may be used only after the cloud logout.
  def move_to_local
    logout!
    channel.use_local_bot_api!(true)
  end

  # The other way round: after the local logout, no call may reach our own server again.
  def move_to_cloud
    channel.use_local_bot_api!(false)
    sleep(wait) # calls that already read the old setting
    logout!(local_url)
  rescue Error
    return if force

    channel.use_local_bot_api!(true)
    raise
  end

  def logout!(url = channel.telegram_api_url)
    result = call('logOut', {}, url)
    raise Error, "Logout failed: #{result['description']}. Nothing was changed" unless result['ok']
  end

  def set_webhook
    deadline = WEBHOOK_DEADLINE.from_now
    until (result = call('setWebhook', { url: channel.webhook_url }))['ok']
      raise Error, "WEBHOOK NOT SET: #{result['description']}. The bot receives nothing until it is" if Time.current > deadline

      sleep(wait)
    end
  end

  # Errors carry the class only: URLs contain the bot token.
  def call(method, body = {}, url = channel.telegram_api_url)
    response = HTTParty.post("#{url}/#{method}", body: body, timeout: 60, max_retries: 0).parsed_response
    response.is_a?(Hash) ? response : { 'ok' => false, 'description' => 'unexpected answer' }
  rescue StandardError => e
    { 'ok' => false, 'description' => e.class.name }
  end
end
