require "openssl"
require "digest"
require "json"
require "http"

# Semi → Rice 的只读 S2S 客户端。请求用 HMAC-SHA256 签名，身份只传 semi_sub。
class RiceBridgeClient
  CONNECT_TIMEOUT = 3
  READ_TIMEOUT = 5

  class << self
    def base_url
      ENV["RICE_BRIDGE_URL"].to_s.strip.sub(%r{/+\z}, "")
    end

    def secret
      ENV["RICE_BRIDGE_SECRET"].to_s
    end

    def configured?
      base_url.present? && secret.present?
    end

    def sign(secret:, method:, path:, raw_body:, timestamp:)
      body_hash = Digest::SHA256.hexdigest(raw_body.to_s)
      payload = "#{timestamp}\n#{method.to_s.upcase}\n#{path}\n#{body_hash}"
      OpenSSL::HMAC.hexdigest("SHA256", secret, payload)
    end

    def fetch_wallet(user, **opts)
      new(**opts).fetch_wallet(user)
    end
  end

  def initialize(base_url: self.class.base_url, secret: self.class.secret, http_client: nil, clock: -> { Time.now.to_i })
    @base_url = base_url.to_s.strip.sub(%r{/+\z}, "")
    @secret = secret.to_s
    @http_client = http_client
    @clock = clock
  end

  def configured?
    @base_url.present? && @secret.present?
  end

  def fetch_wallet(user)
    post_json("/api/semi/wallet", { semi_sub: user.id.to_s })
  end

  private

  def post_json(path, payload)
    return { ok: false, enabled: false, error: "not_configured" } unless configured?

    raw_body = JSON.generate(payload)
    timestamp = @clock.call.to_s
    signature = self.class.sign(
      secret: @secret,
      method: "POST",
      path: path,
      raw_body: raw_body,
      timestamp: timestamp
    )

    headers = {
      "Content-Type" => "application/json",
      "Accept" => "application/json",
      "X-Semi-Timestamp" => timestamp,
      "X-Semi-Signature" => signature
    }

    url = "#{@base_url}#{path}"
    client = @http_client || HTTP.timeout(connect: CONNECT_TIMEOUT, read: READ_TIMEOUT)
    response = client.headers(headers).post(url, body: raw_body)

    status = response.status.to_i
    body_str = response.body.to_s

    if status >= 200 && status < 300
      parsed = JSON.parse(body_str)
      { ok: true, enabled: true, body: parsed }
    else
      parsed_err = begin
        JSON.parse(body_str)
      rescue JSON::ParserError
        {}
      end
      upstream_error = parsed_err.is_a?(Hash) ? parsed_err["error"].presence : nil
      Rails.logger.warn("[RiceBridgeClient] POST #{path} failed with HTTP #{status} (#{upstream_error || 'unknown'})")
      {
        ok: false,
        enabled: true,
        status: status,
        error: "upstream_http_#{status}",
        upstream_error: upstream_error
      }
    end
  rescue JSON::ParserError => e
    Rails.logger.warn("[RiceBridgeClient] POST #{path} invalid JSON (#{e.class})")
    { ok: false, enabled: true, error: "invalid_json" }
  rescue StandardError => e
    Rails.logger.warn("[RiceBridgeClient] POST #{path} request error (#{e.class})")
    { ok: false, enabled: true, error: "request_failed" }
  end
end
