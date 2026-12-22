defmodule YouCongressWeb.AuthorFeedControllerTest do
  use YouCongressWeb.ConnCase, async: true

  import YouCongress.AuthorsFixtures

  alias YouCongress.Opinions.Opinion
  alias YouCongress.Repo

  test "each profile route serves the author's public quotes and comments as RSS", %{conn: conn} do
    author = author_fixture(%{name: "Ada & Co.", username: "adawriter", twin_enabled: true})
    published_at = ~N[2026-03-10 12:00:00]

    comment =
      Repo.insert!(%Opinion{
        author_id: author.id,
        content: "An <example> & a control character\v",
        inserted_at: published_at
      })

    quote =
      Repo.insert!(%Opinion{
        author_id: author.id,
        content: "A sourced quote",
        source_text: "A book",
        date: ~D[2025-11-19],
        inserted_at: NaiveDateTime.add(published_at, -1, :day)
      })

    Repo.insert!(%Opinion{author_id: author.id, content: "Generated opinion", twin: true})
    Repo.insert!(%Opinion{author_id: author_fixture().id, content: "Another author's comment"})

    conn = put_req_header(conn, "accept", "application/rss+xml")

    for path <- [
          ~p"/@adawriter/rss",
          ~p"/x/#{author.twitter_username}/rss",
          ~p"/a/#{author.id}/rss"
        ] do
      response = get(conn, path)
      assert get_resp_header(response, "content-type") == ["application/rss+xml; charset=utf-8"]
      body = response(response, 200)
      assert {_document, []} = :xmerl_scan.string(:binary.bin_to_list(body))
      assert body =~ "<title>Ada &amp; Co. on YouCongress</title>"
      assert body =~ ~s(href="#{url(~p"/@adawriter/rss")}" rel="self")
      assert tags(body, "pubDate") == ["Wed, 19 Nov 2025 00:00:00 GMT"]

      assert body =~
               "<description>An &amp;lt;example&amp;gt; &amp;amp; a control character</description>"

      refute body =~ "<example>"

      quote_url = url(~p"/c/#{quote.id}")
      comment_url = url(~p"/c/#{comment.id}")
      assert tags(body, "guid") == [quote_url, comment_url]
      assert conn |> get(path <> "?sort=date") |> response(200) == body

      added = conn |> get(path <> "?sort=added") |> response(200)
      assert added =~ ~s(href="#{url(~p"/@adawriter/rss?sort=added")}" rel="self")
      assert tags(added, "guid") == [comment_url, quote_url]

      assert tags(added, "pubDate") == [
               "Tue, 10 Mar 2026 12:00:00 GMT",
               "Mon, 09 Mar 2026 12:00:00 GMT"
             ]
    end
  end

  test "profiles advertise both sort modes even when their feed is empty", %{conn: conn} do
    author = author_fixture(%{twitter_username: nil})
    feed_url = url(~p"/a/#{author.id}/rss")
    html = conn |> get(~p"/a/#{author.id}") |> html_response(200)
    document = Floki.parse_document!(html)

    selector = ~s(head link[rel="alternate"][type="application/rss+xml"])

    assert Floki.attribute(document, selector, "href") == [feed_url, feed_url <> "?sort=added"]

    assert Floki.attribute(document, selector, "title") == [
             "RSS by quote date",
             "RSS by date added"
           ]

    assert document |> Floki.find(~s(a[href="#{feed_url}"])) |> Floki.text() == "RSS"

    body = conn |> get(~p"/a/#{author.id}/rss") |> response(200)
    assert body =~ "<channel>"
    refute body =~ "<item>"
  end

  test "unknown authors and invalid IDs return 404", %{conn: conn} do
    for path <- [
          ~p"/@missing/rss",
          ~p"/x/missing/rss",
          ~p"/a/0/rss",
          ~p"/a/invalid/rss",
          ~p"/a/9223372036854775808/rss"
        ] do
      assert conn |> get(path) |> response(404) == "Author not found."
    end
  end

  defp tags(body, tag) do
    ~r/<#{tag}>([^<]+)<\/#{tag}>/
    |> Regex.scan(body, capture: :all_but_first)
    |> List.flatten()
  end
end
