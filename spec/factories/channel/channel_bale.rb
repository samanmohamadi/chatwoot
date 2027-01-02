FactoryBot.define do
  factory :channel_bale, class: 'Channel::Bale' do
    sequence(:bot_token) { |n| "#{n}:bale-bot-token" }
    bot_name { 'bale_test_bot' }
    account

    before(:create) do |channel_bale|
      # we are skipping the calls to Bale
      channel_bale.define_singleton_method(:ensure_valid_bot_token) { nil }
      channel_bale.define_singleton_method(:setup_webhook) { nil }
    end

    after(:create) do |channel_bale|
      create(:inbox, channel: channel_bale, account: channel_bale.account)
    end
  end
end
