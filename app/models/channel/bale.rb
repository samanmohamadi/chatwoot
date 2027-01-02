# == Schema Information
#
# Table name: channel_bale
#
#  id            :bigint           not null, primary key
#  bot_name      :string
#  bot_token     :string           not null
#  webhook_token :string           not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  account_id    :integer          not null
#
# Indexes
#
#  index_channel_bale_on_bot_token      (bot_token) UNIQUE
#  index_channel_bale_on_webhook_token  (webhook_token) UNIQUE
#

# Bale (https://docs.bale.ai) has a bot API modelled on Telegram's, so incoming updates are read by
# the Telegram services. It is its own channel, never a Telegram inbox with another address: Bale and
# Telegram number their users separately, and consumers of our webhooks trust a Telegram id.
class Channel::Bale < ApplicationRecord
  include Channelable

  # TODO: Remove guard once encryption keys become mandatory (target 3-4 releases out).
  encrypts :bot_token, deterministic: true if Chatwoot.encryption_configured?

  self.table_name = 'channel_bale'
  EDITABLE_ATTRS = [:bot_token].freeze
  API_BASE_URL = 'https://tapi.bale.ai'.freeze
  TIMEOUT = 20

  # In the webhook URL instead of the bot token, which would end up in access logs.
  has_secure_token :webhook_token

  before_validation :ensure_valid_bot_token, if: :bot_token_changed?
  validates :bot_token, presence: true, uniqueness: true
  before_save :setup_webhook, if: :bot_token_changed?
  after_update_commit :disconnect_previous_bot, if: :saved_change_to_bot_token?
  after_destroy_commit -> { disconnect(bot_token) }

  def name
    'Bale'
  end

  def webhook_url
    "#{ENV.fetch('FRONTEND_URL', nil)}/webhooks/bale/#{webhook_token}"
  end

  # Always returns Bale's answer as a hash with 'ok', also when there was none.
  def api_request(method, body = {})
    self.class.api_request(bot_token, method, body)
  end

  def self.api_request(token, method, body = {})
    response = HTTParty.post("#{API_BASE_URL}/bot#{token}/#{method}", body: body.compact, timeout: TIMEOUT)
    parse_response(response.body, response.code)
  rescue StandardError => e
    # The class only: messages of network errors may contain the URL, and so the bot token.
    { 'ok' => false, 'error_code' => e.class.name, 'description' => 'Bale could not be reached' }
  end

  def self.parse_response(body, code)
    parsed = JSON.parse(body.to_s)
    return parsed if parsed.is_a?(Hash) && parsed.key?('ok')

    { 'ok' => false, 'error_code' => code, 'description' => 'Unexpected answer from Bale' }
  rescue JSON::ParserError
    { 'ok' => false, 'error_code' => code, 'description' => 'Unexpected answer from Bale' }
  end

  def send_typing_action(conversation)
    chat_id = conversation.additional_attributes['chat_id']
    return false if chat_id.blank?

    api_request('sendChatAction', { chat_id: chat_id, action: 'typing' })['ok']
  end

  # The button the customer pressed shows a spinner until this is called.
  def answer_callback_query(callback_query_id)
    api_request('answerCallbackQuery', { callback_query_id: callback_query_id })
  end

  # The next three are called by the Telegram file and avatar services.
  def local_bot_api?
    false
  end

  def get_telegram_file_path(file_id)
    path = api_request('getFile', { file_id: file_id }).dig('result', 'file_path')
    "#{API_BASE_URL}/file/bot#{bot_token}/#{path}" if path.present?
  end

  # Bale has no getUserProfilePhotos.
  def get_telegram_profile_image_file_id(user_id)
    api_request('getChat', { chat_id: user_id }).dig('result', 'photo', 'big_file_id').presence
  end

  private

  def ensure_valid_bot_token
    self.bot_token = bot_token&.strip
    return if bot_token.blank?

    response = api_request('getMe')
    return self.bot_name = response.dig('result', 'username').presence || response.dig('result', 'first_name') if response['ok']

    errors.add(:bot_token, response['error_code'] == 401 ? 'is invalid' : response['description'])
    throw :abort
  end

  def setup_webhook
    # A new one with every bot token, so that the previous bot cannot post into this inbox.
    self.webhook_token = self.class.generate_unique_secure_token
    return if api_request('setWebhook', { url: webhook_url })['ok']

    errors.add(:bot_token, 'could not be connected: Bale refused the webhook')
    raise ActiveRecord::RecordInvalid, self
  end

  # Not in a job: the token would be stored in the queue. A failure only means that Bale keeps sending
  # updates to a URL that no longer exists.
  def disconnect(token)
    response = self.class.api_request(token, 'deleteWebhook')
    Rails.logger.warn "Bale webhook was not deleted: #{response['error_code']}" unless response['ok']
  end

  # A token starts with the id of its bot. Only when that changed: for a new token of the same bot,
  # this would remove the webhook that was just set.
  def disconnect_previous_bot
    previous = bot_token_before_last_save
    disconnect(previous) if previous.present? && previous.split(':').first != bot_token.split(':').first
  end
end
