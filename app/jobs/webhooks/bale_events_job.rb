class Webhooks::BaleEventsJob < ApplicationJob
  queue_as :default

  def perform(channel_id, update)
    channel = Channel::Bale.find_by(id: channel_id)
    return Rails.logger.warn("Bale event discarded: channel #{channel_id} has no inbox") if channel&.inbox.blank?
    return Rails.logger.warn("Bale event discarded: account #{channel.account_id} is not active") unless channel.account.active?

    process(channel, update.with_indifferent_access)
  end

  private

  def process(channel, update)
    if update[:edited_message].present?
      ::Telegram::UpdateMessageService.new(inbox: channel.inbox, params: update).perform
    elsif update[:message].present? || update[:callback_query].present?
      answer_callback_query(channel, update[:callback_query])
      ::Bale::IncomingMessageService.new(inbox: channel.inbox, params: update).perform
    end
  end

  def answer_callback_query(channel, callback_query)
    id = callback_query[:id] if callback_query.respond_to?(:key?)
    channel.answer_callback_query(id) if id.present?
  end
end
