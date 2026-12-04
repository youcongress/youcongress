defmodule YouCongress.YouTubeTest do
  use ExUnit.Case, async: true

  alias YouCongress.YouTube

  @video_id "RIJJB5B2lHU"
  @jpeg <<255, 216, 255, 224, "thumbnail", 255, 217>>

  setup {Req.Test, :verify_on_exit!}

  test "extracts the same video ID from supported YouTube URLs" do
    for url <- [
          "https://www.youtube.com/watch?v=#{@video_id}&t=20",
          "https://youtube.com/watch?v=#{@video_id}",
          "https://m.youtube.com/watch?v=#{@video_id}",
          "https://youtu.be/#{@video_id}?t=20",
          "https://www.youtube.com/embed/#{@video_id}",
          "https://www.youtube.com/live/#{@video_id}",
          "https://www.youtube.com/shorts/#{@video_id}",
          "https://www.youtube.com/v/#{@video_id}"
        ] do
      assert YouTube.video_id(%{content_type: :video, content_url: url}) == @video_id
    end
  end

  test "rejects non-video content, untrusted hosts and malformed IDs" do
    for url <- [
          "https://youtube.com.evil.example/watch?v=#{@video_id}",
          "https://www.youtube.com@evil.example/watch?v=#{@video_id}",
          "https://evil.example@www.youtube.com/watch?v=#{@video_id}",
          "https://example.com/#{@video_id}",
          "ftp://www.youtube.com/watch?v=#{@video_id}",
          "https://www.youtube.com/watch?v=#{@video_id}%0A",
          "https://youtu.be/too-short",
          "https://youtube.com/",
          "not a URL"
        ] do
      assert YouTube.video_id(%{content_type: :video, content_url: url}) == nil
    end

    assert YouTube.video_id(%{
             content_type: :article,
             content_url: "https://youtu.be/#{@video_id}"
           }) == nil

    assert YouTube.video_id(%{content_type: :video, content_url: nil}) == nil
  end

  test "fetches JPEG bytes from the fixed HTTPS thumbnail URL" do
    Req.Test.expect(__MODULE__, fn conn ->
      assert conn.scheme == :https
      assert conn.host == "i.ytimg.com"
      assert conn.request_path == "/vi/#{@video_id}/hqdefault.jpg"
      assert conn.query_string == ""
      Plug.Conn.send_resp(conn, 200, @jpeg)
    end)

    assert YouTube.thumbnail(@video_id, plug: {Req.Test, __MODULE__}) == {:ok, @jpeg}
  end

  test "rejects invalid IDs without making an upstream request" do
    Req.Test.stub(__MODULE__, fn _conn -> flunk("unexpected upstream request") end)

    for id <- [nil, "", "#{@video_id}\n", "../#{@video_id}", "https://127.0.0.1"] do
      assert YouTube.thumbnail(id, plug: {Req.Test, __MODULE__}) == :error
    end
  end

  test "rejects HTML, SVG, oversized bodies, and unsuccessful upstream responses" do
    for {status, body} <- [
          {200, "<html>Not an image</html>"},
          {200, "<svg onload='alert(1)'/>"},
          {200, @jpeg <> :binary.copy(<<0>>, 512_000)},
          {404, @jpeg},
          {503, "Unavailable"}
        ] do
      Req.Test.expect(__MODULE__, fn conn -> Plug.Conn.send_resp(conn, status, body) end)
      assert YouTube.thumbnail(@video_id, plug: {Req.Test, __MODULE__}) == :error
    end
  end

  test "does not follow upstream redirects" do
    Req.Test.expect(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("location", "http://127.0.0.1/private")
      |> Plug.Conn.send_resp(302, "")
    end)

    assert YouTube.thumbnail(@video_id, plug: {Req.Test, __MODULE__}) == :error
  end

  test "returns an error when the upstream request times out" do
    Req.Test.expect(__MODULE__, &Req.Test.transport_error(&1, :timeout))
    assert YouTube.thumbnail(@video_id, plug: {Req.Test, __MODULE__}) == :error
  end
end
