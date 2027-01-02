# Deletes videos received from Telegram after TELEGRAM_VIDEO_RETENTION_DAYS (blank: keep them).
# Only videos whose Telegram file id we kept: agents can fetch those again from the conversation.
# Telegram does not promise that this works forever, so this is not a way to archive files.
class Telegram::ExpireVideosJob < ApplicationJob
  queue_as :housekeeping

  def perform
    days = ENV['TELEGRAM_VIDEO_RETENTION_DAYS'].to_i
    return unless days.positive?

    # Bale does not say how long a file can be fetched again, so its videos are kept.
    telegram_messages = Message.joins(:inbox).where(inboxes: { channel_type: 'Channel::Telegram' })
    ::Telegram::IncomingFile.videos_received_before(days.days.ago).where(message_id: telegram_messages.select(:id)).find_each do |attachment|
      ::Telegram::IncomingFile.new(channel: attachment.message.inbox.channel, attachment: attachment).expire(days)
    rescue StandardError => e
      Rails.logger.error "Telegram video was not deleted: #{e.class} : attachment_id: #{attachment.id}"
    end
  end
end
