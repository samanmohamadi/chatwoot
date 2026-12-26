# Avatar::AvatarFromUrlJob for bots on our own Bot API server, which returns a path on disk instead of a URL.
class Telegram::AttachLocalAvatarJob < ApplicationJob
  queue_as :purgable

  RETRY_AFTER = 1.hour

  def perform(contact, channel, user_id)
    return if contact.avatar.attached? || recently_tried?(contact)

    file_id = channel.get_telegram_profile_image_file_id(user_id)
    attach(contact, channel, file_id) if file_id
    remember_try(contact)
  rescue StandardError => e
    # An avatar is not worth a retry with every message. The class only: messages may contain the bot token.
    Rails.logger.warn "Telegram avatar could not be fetched: #{e.class} : contact_id: #{contact.id}"
    remember_try(contact)
  end

  private

  def attach(contact, channel, file_id)
    fetched = ::Telegram::FileFetchService.new(channel: channel, file_id: file_id).perform
    contact.avatar.attach(io: fetched.io, filename: fetched.filename, content_type: fetched.content_type)
  ensure
    fetched&.close
  end

  def recently_tried?(contact)
    tried_at = contact.additional_attributes&.dig('last_avatar_sync_at')
    tried_at.present? && Time.zone.parse(tried_at) > RETRY_AFTER.ago
  end

  def remember_try(contact)
    contact.reload
    attributes = (contact.additional_attributes || {}).merge('last_avatar_sync_at' => Time.current.iso8601)
    contact.update_columns(additional_attributes: attributes) # rubocop:disable Rails/SkipsModelValidations
  end
end
