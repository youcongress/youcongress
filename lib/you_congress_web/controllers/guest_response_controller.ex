defmodule YouCongressWeb.GuestResponseController do
  @moduledoc """
  A sessionless endpoint. The browser omits cookies and referrers. A custom
  header plus the same-origin fetch policy prevents cross-origin form posts.
  """
  use YouCongressWeb, :controller
  alias YouCongress.Repo
  alias YouCongress.Reconsiderations.{Guest, GuestLimiter, Reconsideration}

  def submit(conn, params) do
    Appsignal.Tracer.ignore()
    conn = put_resp_header(conn, "cache-control", "no-store")

    with ["1"] <- get_req_header(conn, "x-reconsider"),
         true <- get_req_header(conn, "sec-fetch-site") in [[], ["same-origin"]],
         %{"page" => id, "action" => action}
         when is_integer(id) and id > 0 and id < 9_223_372_036_854_775_807 and
                action in ~w(save restore remove) <- params,
         :ok <- limit(conn, id, action),
         {:ok, data} <- perform(action, id, params) do
      json(conn, data)
    else
      {:error, :rate_limited} ->
        error(conn, 429, "rate_limited")

      {:error, reason} when reason in [:spent, :invalid_receipt, :stale_results] ->
        error(conn, 409, "unavailable")

      _ ->
        error(conn, 422, "invalid")
    end
  rescue
    Ecto.NoResultsError -> error(conn, 404, "missing")
  end

  defp limit(conn, id, action) do
    fly_ip = System.get_env("FLY_APP_NAME") && List.first(get_req_header(conn, "fly-client-ip"))
    ip = fly_ip || to_string(:inet.ntoa(conn.remote_ip))
    if GuestLimiter.allowed?(ip, id, action), do: :ok, else: {:error, :rate_limited}
  end

  defp perform("save", id, params) do
    page =
      Repo.get!(Reconsideration, id, log: false)
      |> Repo.preload(:reconsideration_statements, log: false)

    with true <- page.published,
         :ok <- check_version(page, Map.get(params, "version", 0)),
         {:ok, token} <-
           Guest.save(
             page,
             params["answers"],
             params["request"],
             params["time"],
             params["receipt"]
           ) do
      {:ok, %{receipt: token}}
    end
  end

  defp perform("restore", id, params) do
    with {:ok, answers} <- Guest.restore(id, params["receipt"]), do: {:ok, %{answers: answers}}
  end

  defp perform("remove", id, params) do
    with {:ok, :removed} <- Guest.remove(id, params["receipt"]), do: {:ok, %{removed: true}}
  end

  defp check_version(%{results_version: version}, version), do: :ok
  defp check_version(_, _), do: {:error, :stale_results}

  defp error(conn, status, code), do: conn |> put_status(status) |> json(%{error: code})
end
