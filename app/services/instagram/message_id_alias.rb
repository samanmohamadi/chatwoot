# Meta returns one format of a message id from the Send API and another in webhooks
# (echo, read, reply_to) for the same Instagram message:
#
#   ig_dm_item:1:IGMessageID:<account>:<thread>:<message>      Send API response
#   new_ig_dm_item:1:IGMessageID:<account>:<thread>:<message>  webhooks
#
# Both are Base64 with "Z" escaped as "ZA" and "=" as "ZD". Comparing the raw strings
# never matches, so every reply we send would come back as a second message.
module Instagram::MessageIdAlias
  SEND_PREFIX = 'ig_dm_item:'.freeze
  WEBHOOK_PREFIX = 'new_ig_dm_item:'.freeze

  module_function

  # The Send API form of a webhook message id, or nil when it is not in the webhook form.
  def send_api_id(mid)
    decoded = decode(mid)
    return unless decoded&.start_with?(WEBHOOK_PREFIX)

    encode(decoded.sub(WEBHOOK_PREFIX, SEND_PREFIX))
  end

  def decode(mid)
    mid.to_s.gsub(/Z[AD]/, 'ZA' => 'Z', 'ZD' => '=').unpack1('m0')
  rescue ArgumentError
    nil
  end

  def encode(text)
    [text].pack('m0').gsub(/[Z=]/, 'Z' => 'ZA', '=' => 'ZD')
  end
end
