# Opens one Telegram file for reading. The caller closes the result.
#
# Cloud bots download it from Telegram over HTTPS (20 MB limit). Bots on our own Bot API server
# (see Channel::Telegram#local_bot_api?) get the absolute path of a file that server has already
# written to the volume it shares with us.
class Telegram::FileFetchService
  # Carries no detail and no cause: file paths and URLs contain the bot token.
  class Error < StandardError; end

  Fetched = Struct.new(:io, :filename, :content_type, keyword_init: true) do
    def close
      io.is_a?(Tempfile) ? io.close! : io.close
    end
  end

  DEFAULT_TIMEOUT = 60

  # `copy: false` hands out the server's own file, for large ones. Its path, and so any error raised while
  # reading it, contains the bot token: the caller has to keep such errors out of the logs.
  # The local server answers getFile only once the whole file is downloaded, so large files need a long timeout.
  pattr_initialize [:channel!, :file_id!, { timeout: DEFAULT_TIMEOUT, copy: true }]

  def perform
    channel.local_bot_api? ? open_local_file : download_cloud_file
  rescue Error
    raise
  rescue StandardError => e
    raise Error, e.class.name, cause: nil
  end

  private

  def download_cloud_file
    url = channel.get_telegram_file_path(file_id)
    raise Error, 'download path is blank' if url.blank?

    io = Down.download(url)
    Fetched.new(io: io, filename: io.original_filename, content_type: io.content_type)
  end

  def open_local_file
    path = allowed_path(local_file_path)
    io = copy ? copy_to_tempfile(path) : File.open(path, 'rb')
    Fetched.new(io: io, filename: File.basename(path), content_type: Marcel::MimeType.for(io, name: File.basename(path)))
  end

  def copy_to_tempfile(path)
    tempfile = Tempfile.new('telegram', binmode: true)
    IO.copy_stream(path, tempfile)
    tempfile.rewind
    tempfile
  end

  def local_file_path
    response = HTTParty.get("#{channel.telegram_api_url}/getFile", query: { file_id: file_id }, open_timeout: 10, read_timeout: timeout,
                                                                   max_retries: 0)
    path = response.parsed_response.dig('result', 'file_path') if response.success?
    raise Error, "getFile returned #{response.code}" if path.blank?

    path
  end

  # Only files in the media folders of this bot may be read, whatever the server answers.
  # Its session and database files are directly in the bot folder.
  def allowed_path(path)
    root = File.realpath(File.join(ENV['TELEGRAM_FILES_DIR'].presence || '/var/lib/telegram-bot-api', channel.bot_token))
    real_path = File.realpath(path)
    raise Error, 'path is outside the media folders' unless real_path.start_with?("#{root}/") && File.dirname(real_path) != root
    raise Error, 'not a regular file' unless File.file?(real_path)

    real_path
  end
end
