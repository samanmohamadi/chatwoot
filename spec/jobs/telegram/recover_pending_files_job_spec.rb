require 'rails_helper'

RSpec.describe Telegram::RecoverPendingFilesJob do
  let(:channel) { create(:channel_telegram) }
  let(:message) { create(:message, inbox: channel.inbox, account: channel.account, conversation: create(:conversation, inbox: channel.inbox)) }

  def placeholder(created_at, updated_at: created_at, meta: { telegram_file: { file_id: 'abc', type: 'video' } })
    message.attachments.create!(account_id: message.account_id, file_type: :fallback, fallback_title: 'Receiving', meta: meta, created_at: created_at,
                                updated_at: updated_at)
  end

  it 'enqueues lost downloads only' do
    lost = placeholder(1.hour.ago)
    placeholder(1.minute.ago)
    placeholder(1.hour.ago, meta: {})

    expect { described_class.perform_now }.to have_enqueued_job(Telegram::AttachFileJob).once.with(lost)
  end

  it 'leaves files alone whose job is still trying, and does not enqueue one twice' do
    placeholder(2.hours.ago, updated_at: 20.minutes.ago)
    placeholder(1.hour.ago)

    expect { 2.times { described_class.perform_now } }.to have_enqueued_job(Telegram::AttachFileJob).once
  end

  it 'counts the time from a second request, not from the message' do
    placeholder(40.days.ago, updated_at: 1.hour.ago, meta: { telegram_file: { file_id: 'abc', type: 'video', requested_at: 1.hour.ago.utc.iso8601 } })
    expect { described_class.perform_now }.to have_enqueued_job(Telegram::AttachFileJob).once
  end

  it 'gives up on old ones' do
    old = placeholder(7.hours.ago)

    expect { described_class.perform_now }.not_to have_enqueued_job(Telegram::AttachFileJob)
    expect(old.reload).to have_attributes(fallback_title: start_with('Video could not be received'), external_url: include('/telegram_files/'))
  end
end
