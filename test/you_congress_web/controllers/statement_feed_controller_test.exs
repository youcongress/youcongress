defmodule YouCongressWeb.StatementFeedControllerTest do
  use YouCongressWeb.ConnCase, async: true

  import YouCongress.HallsFixtures

  alias YouCongress.Repo
  alias YouCongress.Statements
  alias YouCongress.Statements.Statement

  test "the global feed includes untagged statements and orders them by publication date", %{
    conn: conn
  } do
    newest =
      Repo.insert!(%Statement{
        title: "AI governance & <oversight>",
        slug: "ai-oversight",
        inserted_at: ~N[2026-03-10 12:00:00]
      })

    older =
      Repo.insert!(%Statement{
        title: "An older governance statement",
        slug: "older-governance",
        inserted_at: ~N[2026-03-09 12:00:00]
      })

    untagged =
      Repo.insert!(%Statement{
        title: "A statement without a hall",
        slug: "untagged-statement",
        inserted_at: ~N[2026-03-09 12:00:00]
      })

    Repo.insert!(%Statement{title: "A legacy statement without a slug"})

    conn = put_req_header(conn, "accept", "application/rss+xml")
    global = get(conn, ~p"/statements/rss")
    body = response(global, 200)
    assert get_resp_header(global, "content-type") == ["application/rss+xml; charset=utf-8"]
    assert {_xml, []} = :xmerl_scan.string(:binary.bin_to_list(body))
    assert body =~ "<title>AI governance &amp; &lt;oversight&gt;</title>"
    assert body =~ "<pubDate>Tue, 10 Mar 2026 12:00:00 GMT</pubDate>"
    assert body =~ ~s(href="#{url(~p"/statements/rss")}" rel="self")
    assert statement_guids(global) == Enum.map([newest, untagged, older], &guid/1)

    assert {:ok, updated} = Statements.update_statement(newest, %{slug: "updated-ai-oversight"})
    updated_feed = get(conn, ~p"/statements/rss")
    assert response(updated_feed, 200) =~ "<link>#{url(~p"/p/#{updated.slug}")}</link>"
    assert statement_guids(updated_feed) == statement_guids(global)
  end

  test "the homepage, Explore, and hall pages advertise their feeds", %{conn: conn} do
    hall_fixture(%{name: "feed-test-hall"})
    global_feed = url(~p"/statements/rss")
    hall_feed = url(~p"/h/feed-test-hall/rss")
    selector = ~s(head link[rel="alternate"][type="application/rss+xml"])

    home = conn |> get(~p"/") |> html_response(200) |> Floki.parse_document!()
    assert Floki.attribute(home, selector, "href") == [global_feed]

    for {page, feed, other_feeds, label} <- [
          {~p"/explore", global_feed, [], "Statements RSS"},
          {~p"/h/feed-test-hall", hall_feed, [url(~p"/h/feed-test-hall/rss?sort=added")],
           "Quotes RSS"}
        ] do
      document = conn |> get(page) |> html_response(200) |> Floki.parse_document!()

      assert Floki.attribute(document, selector, "href") == [feed | other_feeds]
      assert document |> Floki.find(~s(a[href="#{feed}"])) |> Floki.text() =~ label
    end
  end

  defp statement_guids(conn) do
    ~r/<guid isPermaLink="false">([^<]+)<\/guid>/
    |> Regex.scan(response(conn, 200), capture: :all_but_first)
    |> List.flatten()
  end

  defp guid(statement), do: "urn:youcongress:statement:#{statement.id}"
end
