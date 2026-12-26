# Picks up Telegram files whose download job was lost, for example when Redis was down or
# Sidekiq was killed, so that no message says "Receiving..." forever.
class Telegram::RecoverPendingFilesJob < ApplicationJob
  queue_as :scheduled_jobs

  # Every attempt touches the attachment. The longest gap between two is a 15 minute download and a 12 minute wait.
  STALE_AFTER = 45.minutes
  GIVE_UP_AFTER = 6.hours

  def perform
    ::Telegram::IncomingFile.pending.where(updated_at: ...STALE_AFTER.ago).find_each do |attachment|
      file = ::Telegram::IncomingFile.new(channel: attachment.message.inbox.channel, attachment: attachment)
      if file.requested_at < GIVE_UP_AFTER.ago
        ::Telegram::AttachFileJob.new(attachment).give_up(StandardError.new('expired'))
      else
        ::Telegram::AttachFileJob.perform_later(attachment)
        attachment.touch # rubocop:disable Rails/SkipsModelValidations
      end
    end
  end
end
