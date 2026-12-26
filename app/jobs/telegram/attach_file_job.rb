# Receives a Telegram file that was too large, or failed, to be attached with its message,
# and swaps it into the placeholder attachment (see Telegram::IncomingFile).
class Telegram::AttachFileJob < MutexApplicationJob
  # This queue has its own two threads (config/initializers/sidekiq.rb). A download can take many
  # minutes, and would otherwise hold the threads that deliver messages.
  queue_as :telegram_files

  LOCK_KEY = 'TELEGRAM_FILE_LOCK::%<attachment_id>s'.freeze
  LOCK_TIMEOUT = ::Telegram::IncomingFile::LARGE_FILE_TIMEOUT + 5.minutes.to_i

  retry_on ::Telegram::FileFetchService::Error, wait: :polynomially_longer, attempts: 6 do |job, error|
    job.give_up(error)
  end

  def perform(attachment)
    key = format(LOCK_KEY, attachment_id: attachment.id)
    with_lock(key, LOCK_TIMEOUT) do
      receive(attachment.reload)
    ensure
      # Sidekiq stops a job with an Interrupt, which with_lock does not rescue. The job runs again right after the restart.
      Redis::LockManager.new.unlock(key)
    end
  rescue LockAcquisitionError, ActiveRecord::RecordNotFound
    nil # another job has it, or the message was deleted
  end

  def give_up(error)
    attachment = arguments.first
    Rails.logger.error "Telegram file was not received: #{error.message} : attachment_id: #{attachment.id}"
    broadcast(attachment) if incoming_file(attachment).give_up
  end

  private

  def receive(attachment)
    file = incoming_file(attachment)
    return unless file.pending?

    # Tells Telegram::RecoverPendingFilesJob that this file still has a job.
    attachment.touch # rubocop:disable Rails/SkipsModelValidations
    return unless file.receive_pending

    broadcast(attachment)
    file.notify_if_too_large
  rescue ::Telegram::FileFetchService::Error
    raise
  rescue StandardError => e
    # Read errors name the file, and its path contains the bot token.
    raise ::Telegram::FileFetchService::Error, e.class.name, cause: nil
  end

  def incoming_file(attachment)
    ::Telegram::IncomingFile.new(channel: attachment.message.inbox.channel, attachment: attachment)
  end

  # The file is saved by now. A missed live update only means agents see it after a reload.
  def broadcast(attachment)
    Message.find(attachment.message_id).send_update_event
  rescue StandardError => e
    Rails.logger.error "Telegram file update was not announced: #{e.class} : attachment_id: #{attachment.id}"
  end
end
