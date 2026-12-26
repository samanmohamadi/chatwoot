require 'rails_helper'

RSpec.describe Telegram::AttachLocalAvatarJob do
  let(:channel) { create(:channel_telegram) }
  let(:contact) { create(:contact, account: channel.account) }
  let(:fetched) do
    Telegram::FileFetchService::Fetched.new(io: File.open('spec/assets/avatar.png', 'rb'), filename: 'file_1.png', content_type: 'image/png')
  end

  before { allow(channel).to receive(:get_telegram_profile_image_file_id).and_return('photo') }

  it 'attaches the photo' do
    allow(Telegram::FileFetchService).to receive(:new).and_return(instance_double(Telegram::FileFetchService, perform: fetched))
    described_class.perform_now(contact, channel, 23)
    expect(contact.reload.avatar).to be_attached
    expect(fetched.io).to be_closed
  end

  it 'does not ask again within the hour' do
    allow(channel).to receive(:get_telegram_profile_image_file_id).and_return(nil)
    2.times { described_class.perform_now(contact, channel, 23) }
    expect(channel).to have_received(:get_telegram_profile_image_file_id).once
  end

  it 'neither raises nor asks again after an error, and logs no detail' do
    allow(channel).to receive(:get_telegram_profile_image_file_id).and_raise(Errno::ECONNREFUSED, '111:secret')
    allow(Rails.logger).to receive(:warn)
    2.times { described_class.perform_now(contact, channel, 23) }
    expect(channel).to have_received(:get_telegram_profile_image_file_id).once
    expect(Rails.logger).not_to have_received(:warn).with(include('secret'))
  end
end
