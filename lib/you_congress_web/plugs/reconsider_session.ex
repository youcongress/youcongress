defmodule YouCongressWeb.Plugs.ReconsiderSession do
  @moduledoc "Keep anonymous questionnaires out of analytics and retire the old browser ID."
  import Plug.Conn

  def init(opts), do: opts

  def call(conn, _) do
    conn
    |> assign(:guest_questionnaire, is_nil(conn.assigns.current_user))
    |> put_resp_header("referrer-policy", "no-referrer")
    |> expire_old_cookie()
  end

  defp expire_old_cookie(conn) do
    if conn.req_cookies["_you_congress_reconsider"],
      do: delete_resp_cookie(conn, "_you_congress_reconsider"),
      else: conn
  end
end
