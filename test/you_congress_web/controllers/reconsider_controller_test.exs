defmodule YouCongressWeb.ReconsiderControllerTest do
  use YouCongressWeb.ConnCase, async: false

  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures

  alias YouCongress.Reconsiderations
  alias YouCongress.Repo

  @jpeg <<255, 216, 255, 224, "thumbnail", 255, 217>>

  setup {Req.Test, :verify_on_exit!}

  setup do
    original = Application.fetch_env(:you_congress, :youtube_thumbnail_req_options)

    Application.put_env(:you_congress, :youtube_thumbnail_req_options,
      plug: {Req.Test, __MODULE__}
    )

    on_exit(fn ->
      case original do
        {:ok, options} ->
          Application.put_env(:you_congress, :youtube_thumbnail_req_options, options)

        :error ->
          Application.delete_env(:you_congress, :youtube_thumbnail_req_options)
      end
    end)

    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        user_fixture(),
        %{
          "title" => "A video preview",
          "content_type" => "video",
          "content_url" => "https://www.youtube.com/watch?v=RIJJB5B2lHU"
        },
        [statement_fixture().id],
        []
      )

    %{reconsideration: reconsideration}
  end

  test "serves a public image without forwarding visitor headers or upstream cookies",
       %{conn: conn, reconsideration: reconsideration} do
    Req.Test.expect(__MODULE__, fn upstream ->
      assert upstream.host == "i.ytimg.com"

      for header <- ["cookie", "referer", "authorization", "x-forwarded-for", "forwarded"] do
        assert get_req_header(upstream, header) == []
      end

      refute get_req_header(upstream, "user-agent") == ["visitor-browser"]

      upstream
      |> put_resp_header("set-cookie", "tracking=upstream")
      |> put_resp_header("location", "https://i.ytimg.com/redirect")
      |> put_resp_content_type("image/jpeg")
      |> send_resp(200, @jpeg)
    end)

    conn =
      conn
      |> put_req_header("accept", "image/avif,image/webp,image/*,*/*;q=0.8")
      |> put_req_header("cookie", "visitor=secret")
      |> put_req_header("authorization", "Bearer visitor-secret")
      |> put_req_header("referer", "https://youcongress.org/private-page")
      |> put_req_header("user-agent", "visitor-browser")
      |> put_req_header("x-forwarded-for", "192.0.2.1")
      |> put_req_header("forwarded", "for=192.0.2.1")
      |> get(~p"/reconsider/#{reconsideration.slug}/thumbnail")

    assert response(conn, 200) == @jpeg
    assert get_resp_header(conn, "content-type") == ["image/jpeg; charset=utf-8"]
    assert get_resp_header(conn, "cache-control") == ["public, max-age=3600"]
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    assert get_resp_header(conn, "cross-origin-resource-policy") == ["same-origin"]
    assert get_resp_header(conn, "set-cookie") == []
    assert get_resp_header(conn, "location") == []
  end

  test "serves a local fallback without redirecting when YouTube is unavailable",
       %{conn: conn, reconsideration: reconsideration} do
    Req.Test.expect(__MODULE__, fn upstream -> send_resp(upstream, 404, "Missing") end)

    conn = get(conn, ~p"/reconsider/#{reconsideration.slug}/thumbnail")
    assert response(conn, 200) =~ "<svg"
    assert get_resp_header(conn, "content-type") == ["image/svg+xml; charset=utf-8"]
    assert get_resp_header(conn, "cache-control") == ["public, max-age=60"]
    assert get_resp_header(conn, "location") == []
    refute conn.resp_body =~ "ytimg.com"
  end

  test "does not fetch previews for unsupported or unpublished content",
       %{conn: conn, reconsideration: reconsideration} do
    Req.Test.stub(__MODULE__, fn _conn -> flunk("unexpected upstream request") end)

    for attrs <- [
          %{content_type: :article},
          %{content_type: :video, content_url: "https://example.com/video"},
          %{content_type: :video, content_url: "https://youtu.be/invalid"}
        ] do
      reconsideration |> Ecto.Changeset.change(attrs) |> Repo.update!()
      assert conn |> get(~p"/reconsider/#{reconsideration.slug}/thumbnail") |> response(404) == ""
    end

    reconsideration |> Ecto.Changeset.change(published: false) |> Repo.update!()

    assert_error_sent(404, fn ->
      get(conn, ~p"/reconsider/#{reconsideration.slug}/thumbnail")
    end)

    assert_error_sent(404, fn ->
      get(conn, ~p"/reconsider/missing-preview/thumbnail")
    end)
  end
end
