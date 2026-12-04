defmodule YouCongressWeb.ReconsiderController do
  use YouCongressWeb, :controller

  alias YouCongress.Reconsiderations
  alias YouCongress.YouTube

  @unavailable_preview """
  <svg xmlns="http://www.w3.org/2000/svg" width="480" height="270" viewBox="0 0 480 270">
    <rect width="480" height="270" fill="#1f2937"/>
  </svg>
  """

  def thumbnail(conn, %{"slug" => slug}) do
    reconsideration = Reconsiderations.get_reconsideration_by_slug!(slug)

    conn =
      conn
      |> put_resp_header("x-content-type-options", "nosniff")
      |> put_resp_header("cross-origin-resource-policy", "same-origin")

    case YouTube.video_id(reconsideration) do
      nil ->
        send_resp(conn, :not_found, "")

      video_id ->
        send_thumbnail(conn, video_id)
    end
  end

  defp send_thumbnail(conn, video_id) do
    options = Application.get_env(:you_congress, :youtube_thumbnail_req_options, [])

    case YouTube.thumbnail(video_id, options) do
      {:ok, image} ->
        conn
        |> put_resp_content_type("image/jpeg")
        |> put_resp_header("cache-control", "public, max-age=3600")
        |> send_resp(:ok, image)

      :error ->
        conn
        |> put_resp_content_type("image/svg+xml")
        |> put_resp_header("cache-control", "public, max-age=60")
        |> send_resp(:ok, @unavailable_preview)
    end
  end

  def redirect_to_creator(conn, %{"slug" => slug}) do
    reconsideration = Reconsiderations.get_reconsideration_by_slug!(slug)

    conn
    |> put_status(:moved_permanently)
    |> redirect(to: ~p"/@#{reconsideration.creator.username}/r/#{reconsideration.slug}")
  end
end
