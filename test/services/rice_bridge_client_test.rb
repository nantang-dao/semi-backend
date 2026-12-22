require "test_helper"

class RiceBridgeClientTest < ActiveSupport::TestCase
  FakeResponse = Struct.new(:status, :body)

  class FakeHttp
    attr_reader :last_headers, :last_url, :last_body

    def initialize(response: nil, error: nil)
      @response = response
      @error = error
    end

    def headers(h)
      @last_headers = h
      self
    end

    def post(url, body:)
      @last_url = url
      @last_body = body
      raise @error if @error

      @response
    end
  end

  test "未配置地址或密钥时不发请求" do
    user = User.create!(handle: "rice-#{SecureRandom.hex(3)}")
    client = RiceBridgeClient.new(base_url: "", secret: "")

    assert_not client.configured?
    res = client.fetch_wallet(user)
    assert_equal false, res[:ok]
    assert_equal false, res[:enabled]
    assert_equal "not_configured", res[:error]
  end

  test "用 HMAC 签名并只发送 semi_sub" do
    user = User.create!(handle: "rice-#{SecureRandom.hex(3)}")
    fake_http = FakeHttp.new(
      response: FakeResponse.new(200, JSON.generate({ data: { linked: true, balance: 10, frozen: 0 } }))
    )
    client = RiceBridgeClient.new(
      base_url: "http://127.0.0.1:4000/",
      secret: "shared-s2s-secret",
      http_client: fake_http,
      clock: -> { 1_700_000_000 }
    )

    res = client.fetch_wallet(user)
    assert_equal true, res[:ok]
    assert_equal "http://127.0.0.1:4000/api/semi/wallet", fake_http.last_url
    payload = JSON.parse(fake_http.last_body)
    assert_equal({ "semi_sub" => user.id.to_s }, payload)
    assert_equal "1700000000", fake_http.last_headers["X-Semi-Timestamp"]

    expected = RiceBridgeClient.sign(
      secret: "shared-s2s-secret",
      method: "POST",
      path: "/api/semi/wallet",
      raw_body: fake_http.last_body,
      timestamp: "1700000000"
    )
    assert_equal expected, fake_http.last_headers["X-Semi-Signature"]
  end

  test "与 Rice 端共享固定 HMAC 向量" do
    signature = RiceBridgeClient.sign(
      secret: "test-bridge-secret",
      method: "POST",
      path: "/api/semi/wallet",
      raw_body: '{"semi_sub":"3n5a5ihucklbq"}',
      timestamp: "1700000000"
    )

    assert_equal "c7e5d2de1200ba2c85cf60023ecdd4870cac8b4d0cd99ac6314bde363b787618", signature
  end

  test "上游非 2xx 返回失败标记" do
    user = User.create!(handle: "rice-#{SecureRandom.hex(3)}")
    fake_http = FakeHttp.new(
      response: FakeResponse.new(503, JSON.generate({ error: "bridge_not_configured" }))
    )
    client = RiceBridgeClient.new(base_url: "http://127.0.0.1:4000", secret: "s", http_client: fake_http)

    res = client.fetch_wallet(user)
    assert_equal false, res[:ok]
    assert_equal true, res[:enabled]
    assert_equal "upstream_http_503", res[:error]
  end

  test "网络异常返回失败标记" do
    user = User.create!(handle: "rice-#{SecureRandom.hex(3)}")
    fake_http = FakeHttp.new(error: Errno::ECONNREFUSED.new)
    client = RiceBridgeClient.new(base_url: "http://127.0.0.1:4000", secret: "s", http_client: fake_http)

    res = client.fetch_wallet(user)
    assert_equal false, res[:ok]
    assert_equal "request_failed", res[:error]
  end
end
