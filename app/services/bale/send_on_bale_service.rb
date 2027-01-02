# What was delivered is remembered on the message and its attachments, so that retrying a message that
# failed halfway sends only the rest.
class Bale::SendOnBaleService < Base::SendOnChannelService
  SENT_KEY = 'bale_message_id'.freeze

  private

  def channel_class
    Channel::Bale
  end

  def perform_reply
    return if message.failed? # a retry resets the status first

    attachments = ::Bale::SendAttachmentsService.new(message: message)
    error = attachments.problem
    return fail_message(error) if error

    message_id = deliver(attachments)
    message.update!(source_id: message_id) if message_id.present? && !message.failed?
  end

  # Returns the Bale id of the last part sent.
  def deliver(attachments)
    text_id = send_text if message.outgoing_content.present?
    return if message.failed?

    attachments.perform || text_id
  end

  def send_text
    sent = message.additional_attributes&.dig(SENT_KEY)
    return sent if sent

    response = channel.api_request(
      'sendMessage',
      {
        chat_id: conversation.additional_attributes['chat_id'],
        text: message.outgoing_content,
        reply_markup: reply_markup,
        reply_to_message_id: message.content_attributes['in_reply_to_external_id']
      }
    )
    return fail_message(response) unless response['ok']

    response.dig('result', 'message_id').tap { |id| remember_text(id) if message.attachments.present? }
  end

  def remember_text(message_id)
    message.update!(additional_attributes: (message.additional_attributes || {}).merge(SENT_KEY => message_id))
  end

  def fail_message(response)
    Messages::StatusUpdateService.new(message, 'failed', "#{response['error_code']}, #{response['description']}").perform
    nil
  end

  # A value over Bale's 64 bytes is not shortened: the answer would be another one than was offered.
  # Bale refuses it, and the message shows as failed.
  def reply_markup
    return unless message.content_type == 'input_select'

    buttons = Array(message.content_attributes['items']).map do |item|
      [{ text: item['title'], callback_data: item['value'] }]
    end
    { inline_keyboard: buttons }.to_json
  end
end
