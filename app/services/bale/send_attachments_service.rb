require 'faraday/multipart'

# Sends every attachment as its own Bale message, and stops at the first one that fails.
# The files are uploaded: passing a URL has lower size limits, and only works if Bale can reach our storage.
# https://docs.bale.ai
class Bale::SendAttachmentsService
  MAX_FILE_SIZE = 50.megabytes
  MAX_PHOTO_SIZE = 10.megabytes
  SENT_KEY = Bale::SendOnBaleService::SENT_KEY
  PHOTO_TYPES = %w[image/jpeg image/png image/webp].freeze

  pattr_initialize [:message!]

  # Why this message cannot be sent at all, known before any part of it is.
  def problem
    return error(400, 'An attachment has no file') unless message.attachments.all? { |attachment| attachment.file.attached? }

    error(413, "Bale accepts files up to #{MAX_FILE_SIZE / 1.megabyte} MB") if message.attachments.any? { |a| a.file.blob.byte_size > MAX_FILE_SIZE }
  end

  # Returns the Bale id of the last message sent, or nil.
  def perform
    message_id = nil
    # Sorted: the database returns them in any order, and a changed row often last.
    message.attachments.sort_by(&:id).each do |attachment|
      message_id = attachment.meta&.dig(SENT_KEY)
      next if message_id

      response = send_attachment(attachment)
      return fail_message(response) unless response['ok']

      message_id = response.dig('result', 'message_id')
      attachment.update!(meta: (attachment.meta || {}).merge(SENT_KEY => message_id))
    end
    message_id
  end

  private

  def send_attachment(attachment)
    blob = attachment.file.blob
    method, field = method_for(attachment, blob)
    blob.open { |file| upload(method, field, file, blob) }
  rescue StandardError => e
    # The class only: the message may contain the URL, and so the bot token.
    error(e.class.name, 'The file could not be sent to Bale')
  end

  def method_for(attachment, blob)
    return %w[sendPhoto photo] if attachment.image? && PHOTO_TYPES.include?(blob.content_type) && blob.byte_size <= MAX_PHOTO_SIZE
    return %w[sendAudio audio] if attachment.audio?
    return %w[sendVideo video] if attachment.video?

    %w[sendDocument document]
  end

  def upload(method, field, file, blob)
    payload = {
      chat_id: message.conversation.additional_attributes['chat_id'],
      reply_to_message_id: message.content_attributes['in_reply_to_external_id']
    }.compact
    payload[field.to_sym] = Faraday::Multipart::FilePart.new(file, blob.content_type.presence || 'application/octet-stream', blob.filename.to_s)
    response = connection.post("#{Channel::Bale::API_BASE_URL}/bot#{channel.bot_token}/#{method}", payload)
    Channel::Bale.parse_response(response.body, response.status)
  end

  def connection
    @connection ||= Faraday.new do |f|
      f.request :multipart
      f.options.timeout = 300
      f.options.open_timeout = 20
    end
  end

  def error(code, description)
    { 'ok' => false, 'error_code' => code, 'description' => description }
  end

  def fail_message(response)
    Messages::StatusUpdateService.new(message, 'failed', "#{response['error_code']}, #{response['description']}").perform
    nil
  end

  def channel
    @channel ||= message.inbox.channel
  end
end
