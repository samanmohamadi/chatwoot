# Receives the file of an incoming Telegram message into its attachment: small files with the
# message, large ones later through Telegram::AttachFileJob. Until the file is there, or when it
# cannot be received, the attachment is a `fallback` one whose title says so.
#
# What is needed to fetch the file is kept in the attachment's meta while it is pending, so
# Telegram::RecoverPendingFilesJob can pick up downloads whose job was lost.
class Telegram::IncomingFile
  META_KEY = 'telegram_file'.freeze
  # Kept after the file was received, or failed, so that it can be fetched again.
  SOURCE_KEY = 'telegram_source'.freeze
  LINK_PURPOSE = :telegram_file
  INLINE_LIMIT = 20.megabytes # also the download limit of Telegram's cloud server
  DEFAULT_LIMIT_MB = 100
  LARGE_FILE_TIMEOUT = 15.minutes.to_i

  pattr_initialize [:channel!, :attachment!]

  def self.pending
    Attachment.fallback.where('attachments.meta ? :key', key: META_KEY)
  end

  def self.videos_received_before(time)
    Attachment.video.where("attachments.meta -> :key ->> 'received_at' < :time", key: SOURCE_KEY, time: time.utc.iso8601)
  end

  # Fills an attachment that is not saved yet. Call `close` once it is.
  def receive(file, file_type)
    @details = details_of(file, file_type)
    return mark(attachment, :too_large) if too_large?(size)
    return mark(attachment, :pending) if defer?

    @fetched = fetch
    return mark(attachment, :too_large) if too_large?(@fetched.io.size)

    fill(attachment, io: @fetched.io, filename: filename, content_type: @fetched.content_type)
  rescue ::Telegram::FileFetchService::Error => e
    log_failure(e)
    mark(attachment, :pending)
  end

  # Fetches the file of a saved, pending attachment.
  def receive_pending
    @fetched = fetch(timeout: LARGE_FILE_TIMEOUT, copy: false)
    return update_pending { |record| mark(record, :too_large) } if too_large?(@fetched.io.size)

    store_blob
    attached = update_pending { |record| fill(record, @blob) }
  ensure
    # Nothing else removes a blob that no attachment uses, and these are large.
    @blob.purge if @blob&.persisted? && !attached
    close
  end

  def give_up
    update_pending { |record| mark(record, :failed) }
  end

  def requested_at
    details['requested_at'].present? ? Time.zone.parse(details['requested_at']) : attachment.created_at
  end

  # Purged before the row changes: if this stops halfway, the next run finds the row again.
  def expire(days)
    @details = attachment.meta.fetch(SOURCE_KEY)
    attachment.file.purge
    attachment.update!(file_type: :fallback, external_url: link(attachment), fallback_title: text(:expired, days: days))
  end

  # Turns a deleted or failed file into a pending one. False when it is neither, for example on a second click.
  def request_again
    attachment.with_lock do
      source = attachment.meta&.dig(SOURCE_KEY)
      next false unless attachment.fallback? && source

      @details = source.except('received_at').merge('requested_at' => Time.current.utc.iso8601, 'again' => true)
      mark(attachment, :pending)
      attachment.save!
    end
  end

  # Call it once the attachment is saved. Not when an agent asked for an old file: the customer did nothing.
  def notify_if_too_large
    return if !@too_large || details['again']

    ::Telegram::FileTooLargeNotice.new(message: attachment.message, limit: human_size(limit)).perform
  end

  def pending?
    attachment.fallback? && (attachment.meta || {}).key?(META_KEY)
  end

  def close
    @fetched&.close
    @fetched = nil
  end

  private

  def details_of(file, file_type)
    { 'file_id' => file[:file_id], 'file_name' => file[:file_name], 'file_size' => file[:file_size], 'type' => file_type.to_s,
      'requested_at' => Time.current.utc.iso8601 }
  end

  def details
    @details ||= (attachment.meta || {})[META_KEY]
  end

  def fetch(**)
    ::Telegram::FileFetchService.new(channel: channel, file_id: details['file_id'], **).perform
  end

  # Saved before the upload, so that a failed upload can be purged too. Marked as analyzed because
  # the analyzer would copy the whole video to /tmp to run ffprobe, which our image does not have.
  def store_blob
    @blob = ActiveStorage::Blob.build_after_unfurling(
      io: @fetched.io, filename: filename, content_type: @fetched.content_type, metadata: { analyzed: true }
    )
    @blob.save!
    @blob.upload_without_unfurling(@fetched.io)
  end

  # Works on a fresh, locked row: the message may have been deleted, or the file attached, during the download.
  def update_pending
    Attachment.transaction do
      record = Attachment.lock.find_by(id: attachment.id)
      next false unless record&.fallback? && record.meta&.key?(META_KEY)

      yield record
      record.save!
      true
    end
  end

  def fill(record, attachable)
    record.assign_attributes(file_type: details['type'], fallback_title: nil, external_url: nil, meta: source_meta, file: attachable)
  end

  def mark(record, state)
    @too_large = state == :too_large
    record.meta = { pending: { META_KEY => details }, failed: source_meta }.fetch(state, {})
    record.external_url = state == :failed ? link(record) : nil
    record.fallback_title = text(state)
  end

  def source_meta
    { SOURCE_KEY => details.except('requested_at', 'again').merge('received_at' => Time.current.utc.iso8601) }
  end

  def link(record)
    "#{ENV.fetch('FRONTEND_URL', nil)}/telegram_files/#{record.signed_id(purpose: LINK_PURPOSE)}"
  end

  def text(state, **)
    I18n.t("conversations.messages.telegram_file.#{state}", locale: channel.account.locale, file: description, limit: human_size(limit),
                                                            messenger: messenger, **)
  end

  # Bale files come through here too, see Channel::Bale.
  def messenger
    I18n.t("conversations.messages.telegram_file.messengers.#{channel.name.downcase}", locale: channel.account.locale)
  end

  def log_failure(error)
    Rails.logger.warn "Telegram file could not be fetched: #{error.message} : inbox_id: #{channel.inbox.id}, size: #{size}"
  end

  # A missing size may be anything, so on our own server it is not worth blocking the message for.
  def defer?
    channel.local_bot_api? && (size.zero? || size > INLINE_LIMIT)
  end

  def too_large?(bytes)
    bytes > limit
  end

  def limit
    return INLINE_LIMIT unless channel.local_bot_api?

    (ENV['TELEGRAM_MAX_FILE_SIZE_MB'].presence || DEFAULT_LIMIT_MB).to_i.megabytes
  end

  def size
    @fetched ? @fetched.io.size : details['file_size'].to_i
  end

  # Telegram's path has a generic name. Prefer the original one, when the message has it.
  def filename
    details['file_name'].presence || @fetched.filename
  end

  def description
    type = I18n.t("conversations.messages.telegram_file.types.#{details['type']}", locale: channel.account.locale)
    size.positive? ? "#{type} (#{human_size(size)})" : type
  end

  def human_size(bytes)
    "#{(bytes / 1.megabyte.to_f).ceil} MB"
  end
end
