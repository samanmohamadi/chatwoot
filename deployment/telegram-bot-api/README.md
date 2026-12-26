# Telegram files over 20 MB

Telegram's cloud Bot API lets a bot download at most 20 MB. Bots that were moved use our own
Bot API server instead, up to `TELEGRAM_MAX_FILE_SIZE_MB` (default 100). Customers who send a larger file
get an automatic message asking them to reduce its size. Bots that are not
moved keep the 20 MB limit, but they too ask customers for a smaller file, and their videos follow the retention below.

## Set up once

1. Deploy an image that contains this code.
2. Next to `docker-compose.yaml`: copy `docker-compose.override.yml`, and create `telegram-bot-api.env` (mode 600) with
   `TELEGRAM_API_ID` and `TELEGRAM_API_HASH`.
3. In `.env`: `TELEGRAM_API_BASE_URL=http://telegram-bot-api:8081`. Bots keep using the cloud server until they are moved.
4. `docker compose config -q`, then `docker compose up -d telegram-bot-api` and `docker compose up -d --no-deps rails sidekiq`.
5. Install `telegram-bot-api-cleanup.cron` after checking its path.

## Old videos

With `TELEGRAM_VIDEO_RETENTION_DAYS=30`, videos from Telegram are deleted after 30 days. The message then shows a link that
downloads the video again. Telegram does not promise to keep a file (the customer may delete the chat), so test a second
download before turning this on. Videos received before this code was deployed have no saved file id and are never deleted.

## Move a bot

At a quiet hour, one bot at a time. No restart is needed.

1. Run `move_bot.rb CHANNEL_ID local` (usage is in the file). It checks both servers before it changes anything.
   **After the logout the bot cannot return to the cloud server for 10 minutes.** Messages sent in the few seconds
   between logout and webhook may be lost. If it stops with WEBHOOK NOT SET, fix the cause and run it again: it continues there.
2. Send a file over 20 MB to the bot and open it in Chatwoot. Send a reply, with and without an attachment.

## Move it back

Wait until no message says "Receiving...", then run `move_bot.rb CHANNEL_ID cloud`. If our own server is
broken, or a second run cannot log out there, stop it (`docker compose stop telegram-bot-api`) and run `move_bot.rb CHANNEL_ID cloud force`. Remove `TELEGRAM_API_BASE_URL`
only after every bot is back.

Bot tokens appear in this server's URLs and folder names. Do not publish its port or paste its logs.
