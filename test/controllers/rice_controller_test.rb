require "test_helper"
require "minitest/mock"

class RiceControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(handle: "rice-#{SecureRandom.hex(3)}")
    @auth = { "Authorization" => "Bearer #{@user.gen_auth_token}" }
    @original_url = ENV["RICE_BRIDGE_URL"]
    @original_secret = ENV["RICE_BRIDGE_SECRET"]
    ENV["RICE_BRIDGE_URL"] = "http://127.0.0.1:4000"
    ENV["RICE_BRIDGE_SECRET"] = "test-secret"
  end

  teardown do
    ENV["RICE_BRIDGE_URL"] = @original_url
    ENV["RICE_BRIDGE_SECRET"] = @original_secret
  end

  def body = JSON.parse(@response.body)

  test "未登录返回 401" do
    get "/rice/balance"
    assert_response :unauthorized
  end

  test "未配置桥时返回 enabled false" do
    ENV["RICE_BRIDGE_URL"] = nil
    ENV["RICE_BRIDGE_SECRET"] = nil

    get "/rice/balance", headers: @auth
    assert_response :success
    assert_equal false, body["enabled"]
    assert_equal false, body["linked"]
  end

  test "已绑定用户返回稻米余额" do
    fake = { ok: true, enabled: true, body: { "data" => { "linked" => true, "balance" => 120, "frozen" => 30 } } }
    RiceBridgeClient.stub(:fetch_wallet, fake) do
      get "/rice/balance", headers: @auth
      assert_response :success
      assert_equal true, body["enabled"]
      assert_equal true, body["linked"]
      assert_equal 120, body["balance"]
      assert_equal 30, body["frozen"]
    end
  end

  test "未绑定用户返回 linked false" do
    fake = { ok: true, enabled: true, body: { "data" => { "linked" => false } } }

    RiceBridgeClient.stub(:fetch_wallet, fake) do
      get "/rice/balance", headers: @auth
      assert_response :success
      assert_equal true, body["enabled"]
      assert_equal false, body["linked"]
    end
  end

  test "忽略客户端传入的 semi_sub 并禁用缓存" do
    seen_user_id = nil
    fake = ->(user) do
      seen_user_id = user.id.to_s
      { ok: true, enabled: true, body: { "data" => { "linked" => false } } }
    end

    RiceBridgeClient.stub(:fetch_wallet, fake) do
      get "/rice/balance", params: { semi_sub: "someone-else" }, headers: @auth
    end

    assert_response :success
    assert_equal @user.id.to_s, seen_user_id
    assert_equal "no-store", @response.headers["Cache-Control"]
  end

  test "上游失败时静默降级" do
    fake = { ok: false, enabled: true, error: "request_failed" }

    RiceBridgeClient.stub(:fetch_wallet, fake) do
      get "/rice/balance", headers: @auth
      assert_response :success
      assert_equal false, body["enabled"]
      assert_equal false, body["linked"]
      assert_equal true, body["unavailable"]
    end
  end
end
