# frozen_string_literal: true

# Finodex fork: deliver mail through the Cloudflare Email Service REST API.
#
# Our host (Hetzner) blocks outbound 25/465 and Cloudflare's SMTP only listens on 465, so mail
# goes over HTTPS instead. Enabled only when both env vars are set; otherwise the stock SMTP
# setup from mailer.rb stays in charge. This file sorts after mailer.rb, and its on_load hook
# runs after the one that applies config.action_mailer, so it wins when enabled.
#
#   CLOUDFLARE_EMAIL_ACCOUNT_ID=<account id>
#   CLOUDFLARE_EMAIL_API_TOKEN=<token with Email Sending: Edit>
#
# Docs: https://developers.cloudflare.com/email-service/api/send-emails/rest-api/
require 'net/http'
require 'json'
require 'base64'

class CloudflareEmailDelivery
  class DeliveryError < StandardError; end

  ENDPOINT = 'https://api.cloudflare.com/client/v4/accounts/%<account_id>s/email/sending/send'
  # Headers the API accepts in `headers`; everything else (Message-ID, Date, ...) is set by
  # Cloudflare and sending it makes the whole request fail.
  PASSTHROUGH_HEADERS = %w[In-Reply-To References List-Unsubscribe List-Unsubscribe-Post List-Id
                           Precedence Auto-Submitted Content-Language].freeze

  attr_accessor :settings

  def initialize(settings)
    @settings = settings
  end

  def deliver!(mail)
    uri = URI(format(ENDPOINT, account_id: settings.fetch(:account_id)))
    request = Net::HTTP::Post.new(uri, 'Content-Type' => 'application/json',
                                       'Authorization' => "Bearer #{settings.fetch(:api_token)}")
    request.body = payload(mail).to_json

    response = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 30) do |http|
      http.request(request)
    end
    body = parse(response.body)

    unless response.is_a?(Net::HTTPSuccess) && body['success']
      errors = Array(body['errors']).map { |e| "#{e['code']} #{e['message']}" }.join('; ')
      raise DeliveryError, "Cloudflare email send failed (HTTP #{response.code}): #{errors.presence || response.body.to_s[0, 300]}"
    end

    result = body['result'] || {}
    Rails.logger.info(
      "[CloudflareEmail] sent message_id=#{result['message_id']} subject=#{mail.subject.inspect} " \
      "delivered=#{Array(result['delivered']).size} queued=#{Array(result['queued']).size} " \
      "bounced=#{Array(result['permanent_bounces']).size}"
    )
    body
  end

  private

  def payload(mail)
    data = {
      from: address(mail[:from]&.addrs&.first),
      to: Array(mail[:to]&.addrs).map { |a| address(a) },
      subject: mail.subject.to_s
    }
    cc = Array(mail[:cc]&.addrs).map { |a| address(a) }
    bcc = Array(mail[:bcc]&.addrs).map { |a| address(a) }
    data[:cc] = cc if cc.any?
    data[:bcc] = bcc if bcc.any?
    data[:reply_to] = mail.reply_to.first if mail.reply_to.present?

    html, text = bodies(mail)
    data[:html] = html if html
    data[:text] = text if text

    headers = PASSTHROUGH_HEADERS.each_with_object({}) do |name, h|
      value = mail.header[name]&.value
      h[name] = value if value.present?
    end
    mail.header.fields.each { |f| headers[f.name] = f.value.to_s if f.name.start_with?('X-') }
    data[:headers] = headers if headers.any?

    attachments = mail.attachments.map { |a| attachment(a) }
    data[:attachments] = attachments if attachments.any?
    data
  end

  def address(addr)
    return nil unless addr

    addr.display_name.present? ? { address: addr.address, name: addr.display_name } : { address: addr.address }
  end

  def bodies(mail)
    pair = if mail.multipart?
             [mail.html_part&.decoded, mail.text_part&.decoded]
           elsif mail.mime_type == 'text/html'
             [mail.decoded, nil]
           else
             [nil, mail.decoded]
           end
    pair.map(&:presence)
  end

  def attachment(part)
    item = {
      filename: part.filename,
      content: Base64.strict_encode64(part.decoded),
      type: part.mime_type,
      disposition: part.inline? ? 'inline' : 'attachment'
    }
    item[:content_id] = part.cid if part.inline? && part.cid.present?
    item
  end

  def parse(raw)
    JSON.parse(raw.to_s)
  rescue JSON::ParserError
    {}
  end
end

if ENV['CLOUDFLARE_EMAIL_ACCOUNT_ID'].present? && ENV['CLOUDFLARE_EMAIL_API_TOKEN'].present?
  ActiveSupport.on_load(:action_mailer) do
    add_delivery_method :cloudflare, CloudflareEmailDelivery,
                        account_id: ENV.fetch('CLOUDFLARE_EMAIL_ACCOUNT_ID'),
                        api_token: ENV.fetch('CLOUDFLARE_EMAIL_API_TOKEN')
    self.delivery_method = :cloudflare
  end
end
