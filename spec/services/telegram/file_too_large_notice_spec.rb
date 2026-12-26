require 'rails_helper'

RSpec.describe Telegram::FileTooLargeNotice do
  let(:message) { create(:message, message_type: :incoming) }

  def notify(for_message = message)
    described_class.new(message: for_message, limit: '100 MB').perform
  end

  it 'checks and sends while it holds the lock of the conversation' do
    conversation = message.conversation
    allow(Conversation).to receive(:find).with(conversation.id).and_return(conversation)
    allow(conversation).to receive(:with_lock) # never yields: nothing may happen outside the lock
    expect { notify }.not_to(change { Message.template.count })
    expect(conversation).to have_received(:with_lock)
  end

  it 'sends again after a while' do
    2.times { notify }
    expect(Message.template.count).to eq(1)
    travel_to(3.minutes.from_now) { notify }
    expect(Message.template.count).to eq(2)
  end

  it 'does not write to customers about a file our side sent' do
    outgoing = create(:message, message_type: :outgoing)
    expect { notify(outgoing) }.not_to(change { Message.template.count })
  end
end
