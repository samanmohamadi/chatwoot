# docker compose exec -T sidekiq bundle exec rails runner deployment/telegram-bot-api/move_bot.rb CHANNEL_ID local|cloud [force]
# See README.md. Prints no token.
begin
  Telegram::MoveBotService.new(
    channel: Channel::Telegram.find(Integer(ARGV.fetch(0))), target: ARGV.fetch(1), force: ARGV[2] == 'force'
  ).perform
  $stdout.puts 'Moved, and the webhook is set.'
rescue Telegram::MoveBotService::Error => e
  abort e.message
end
