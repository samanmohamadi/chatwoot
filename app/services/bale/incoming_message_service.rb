# Bale sends the same updates as Telegram, apart from the differences handled here.
class Bale::IncomingMessageService < Telegram::IncomingMessageService
  def perform
    use_telegram_field_names
    super
  end

  private

  def use_telegram_field_names
    sticker = params.dig(:message, :sticker)
    sticker[:thumb] ||= sticker[:thumbnail] if sticker.respond_to?(:key?) && sticker[:thumbnail].present?
  end

  # No `username` and no `social_telegram_*`: readers of those take them for a Telegram account.
  def additional_attributes
    {
      language_code: telegram_params_language_code,
      social_bale_user_id: telegram_params_from_id,
      social_bale_user_name: telegram_params_username
    }
  end

  # Not through AvatarFromUrlJob: it logs the URL, which contains the bot token.
  def update_contact_avatar
    return if @contact.avatar.attached?

    ::Telegram::AttachLocalAvatarJob.perform_later(@contact, inbox.channel, telegram_params_from_id)
  end
end
