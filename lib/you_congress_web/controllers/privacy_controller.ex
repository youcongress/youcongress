defmodule YouCongressWeb.PrivacyController do
  use YouCongressWeb, :controller

  def export(conn, _params) do
    # Identity comes exclusively from the authenticated session, never URL parameters.
    data = YouCongress.Privacy.AccountExport.build(conn.assigns.current_user)

    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> put_resp_header("pragma", "no-cache")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("content-disposition", ~s(attachment; filename="youcongress-account.json"))
    |> json(data)
  end
end
