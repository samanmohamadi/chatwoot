# The link on a deleted or failed Telegram file, for agents. The signed id is the permission: it can only
# start a download into the conversation the file belongs to, and never returns the file.
class TelegramFilesController < PublicController
  def show
    attachment = Attachment.find_signed(params[:id], purpose: Telegram::IncomingFile::LINK_PURPOSE)
    return head :not_found if attachment.blank?

    started = Telegram::IncomingFile.new(channel: attachment.message.inbox.channel, attachment: attachment).request_again
    Telegram::AttachFileJob.perform_later(attachment) if started

    response.headers['Cache-Control'] = 'no-store'
    render plain: I18n.t('conversations.messages.telegram_file.requested', locale: attachment.account.locale)
  end
end
