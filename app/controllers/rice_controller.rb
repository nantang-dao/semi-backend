class RiceController < ApplicationController
  before_action :authenticate_user

  # GET /rice/balance
  # 用当前登录 SEMI 用户的 id 作为 semi_sub 去 query Rice，不接受客户端传 semi_sub。
  def balance
    response.headers["Cache-Control"] = "no-store"

    unless RiceBridgeClient.configured?
      return render json: { result: "ok", enabled: false, linked: false }
    end

    res = RiceBridgeClient.fetch_wallet(current_user)

    unless res[:ok]
      return render json: { result: "ok", enabled: false, linked: false, unavailable: true }
    end

    data = res[:body]["data"] || {}

    render json: {
      result: "ok",
      enabled: true,
      linked: data["linked"] == true,
      balance: data["balance"].to_i,
      frozen: data["frozen"].to_i
    }
  end
end
