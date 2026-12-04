defmodule YouCongress.YouTube do
  @moduledoc "YouTube video URLs and server-fetched thumbnail previews."

  @max_thumbnail_bytes 512_000

  def video_id(%{content_type: :video, content_url: content_url})
      when is_binary(content_url) do
    with %URI{scheme: scheme, host: host, userinfo: nil} = uri <- URI.parse(content_url),
         true <- scheme in ["http", "https"] and is_binary(host),
         host = host |> String.downcase() |> String.trim_leading("www."),
         video_id when is_binary(video_id) <- extract_video_id(uri, host),
         true <- valid_video_id?(video_id) do
      video_id
    else
      _ -> nil
    end
  end

  def video_id(_reconsideration), do: nil

  # Only the fixed thumbnail host is contacted. No visitor headers are accepted,
  # redirects are disabled, and only bounded JPEG responses are returned.
  def thumbnail(video_id, req_options \\ []) do
    if valid_video_id?(video_id) do
      fetch_thumbnail(video_id, req_options)
    else
      :error
    end
  end

  defp fetch_thumbnail(video_id, req_options) do
    options =
      Keyword.merge(req_options,
        headers: [{"accept", "image/jpeg"}],
        redirect: false,
        retry: false,
        raw: true,
        compressed: false,
        connect_options: [timeout: 3_000],
        receive_timeout: 5_000,
        request_timeout: 5_000,
        into: &collect_thumbnail/2
      )

    case Req.get("https://i.ytimg.com/vi/#{video_id}/hqdefault.jpg", options) do
      {:ok, %Req.Response{status: 200, body: <<255, 216, 255, _::binary>> = body}}
      when byte_size(body) <= @max_thumbnail_bytes ->
        {:ok, body}

      _ ->
        :error
    end
  end

  defp collect_thumbnail({:data, data}, {request, response}) do
    if byte_size(response.body) + byte_size(data) <= @max_thumbnail_bytes do
      {:cont, {request, %{response | body: response.body <> data}}}
    else
      {:halt, {request, %{response | body: :too_large}}}
    end
  end

  defp extract_video_id(uri, "youtu.be"), do: first_path_segment(uri.path)

  defp extract_video_id(uri, host) when host in ["youtube.com", "m.youtube.com"] do
    case String.split(uri.path || "", "/", trim: true) do
      [prefix, video_id | _rest] when prefix in ["embed", "live", "shorts", "v"] ->
        video_id

      _other ->
        uri.query
        |> Kernel.||("")
        |> URI.decode_query()
        |> Map.get("v")
    end
  end

  defp extract_video_id(_uri, _host), do: nil

  defp first_path_segment(path) do
    path
    |> Kernel.||("")
    |> String.split("/", trim: true)
    |> List.first()
  end

  defp valid_video_id?(video_id) when is_binary(video_id),
    do: String.match?(video_id, ~r/\A[A-Za-z0-9_-]{11}\z/)

  defp valid_video_id?(_video_id), do: false
end
