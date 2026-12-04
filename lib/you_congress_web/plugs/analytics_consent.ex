defmodule YouCongressWeb.Plugs.AnalyticsConsent do
  @moduledoc "Removes obsolete analytics consent from returning browsers."

  import Plug.Conn

  @cookie_name "youcongress_cookie_consent"

  def init(opts), do: opts

  def call(conn, _opts) do
    YouCongress.AnalyticsConsent.set_for_process(false)
    conn = conn |> fetch_cookies() |> delete_session(:analytics_consent)

    if Map.has_key?(conn.cookies, @cookie_name),
      do: delete_resp_cookie(conn, @cookie_name, path: "/"),
      else: conn
  end
end
