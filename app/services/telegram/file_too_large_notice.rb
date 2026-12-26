# Asks the customer for a smaller file, as an automatic message in the conversation, so agents see it too.
class Telegram::FileTooLargeNotice
  # An album arrives as one message per file. One notice is enough for all of them.
  REPEAT_AFTER = 2.minutes
  # Our customers read Persian, also in accounts whose dashboard is set to English.
  LOCALE = 'fa'.freeze

  pattr_initialize [:message!, :limit!]

  # Never raises: the customer's message is saved by now, and running its job again would save it twice.
  def perform
    return unless message.incoming?

    # The files of an album are handled at the same time, by different threads.
    conversation = Conversation.find(message.conversation_id)
    conversation.with_lock { send_notice(conversation) unless recently_sent?(conversation) }
  rescue StandardError => e
    Rails.logger.error "Telegram file limit notice was not sent: #{e.class} : message_id: #{message.id}"
  end

  private

  def content
    @content ||= I18n.t('conversations.messages.telegram_file.ask_for_smaller', locale: LOCALE, limit: limit)
  end

  def send_notice(conversation)
    conversation.messages.create!(
      account_id: message.account_id, inbox_id: message.inbox_id, message_type: :template, content: content
    )
  end

  def recently_sent?(conversation)
    conversation.messages.template.exists?(content: content, created_at: REPEAT_AFTER.ago..)
  end
end
