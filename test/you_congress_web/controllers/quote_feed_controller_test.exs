defmodule YouCongressWeb.QuoteFeedControllerTest do
  use YouCongressWeb.ConnCase, async: true

  import YouCongress.HallsFixtures
  import YouCongress.StatementsFixtures

  alias YouCongress.HallsStatements
  alias YouCongress.Opinions.Opinion
  alias YouCongress.OpinionsStatements.OpinionStatement
  alias YouCongress.Repo

  test "hall quote feeds change both the order and publication dates with the sort mode", %{
    conn: conn
  } do
    statement = statement_fixture()
    another_statement = statement_fixture()

    for item <- [statement, another_statement] do
      {:ok, _} = HallsStatements.sync!(item.id, %{main_tag: "ai-governance", other_tags: []})
    end

    newer_quote =
      insert_opinion(statement, %{
        content: "Newer <quote> & text",
        date: ~D[2025-11-19],
        inserted_at: ~N[2026-03-09 12:00:00]
      })

    older_quote =
      insert_opinion(statement, %{
        content: "Older quote added later",
        date: ~D[2024-01-01],
        inserted_at: ~N[2026-03-10 12:00:00]
      })

    undated =
      insert_opinion(statement, %{content: "Undated quote", inserted_at: ~N[2026-03-11 12:00:00]})

    Repo.insert!(%OpinionStatement{
      statement_id: another_statement.id,
      opinion_id: newer_quote.id
    })

    insert_opinion(statement, %{content: "Generated quote", twin: true})
    insert_opinion(statement, %{content: "Unsourced comment", source_text: nil})
    insert_opinion(statement_fixture(), %{content: "Outside this hall"})

    conn = put_req_header(conn, "accept", "application/rss+xml")
    feed = get(conn, ~p"/h/ai-governance/rss")
    assert get_resp_header(feed, "content-type") == ["application/rss+xml; charset=utf-8"]
    body = response(feed, 200)
    assert {_xml, []} = :xmerl_scan.string(:binary.bin_to_list(body))
    assert body =~ "<title>Newer &lt;quote&gt; &amp; text</title>"
    assert tags(body, "guid") == quote_links([newer_quote, older_quote, undated])

    assert tags(body, "pubDate") == [
             "Wed, 19 Nov 2025 00:00:00 GMT",
             "Mon, 01 Jan 2024 00:00:00 GMT"
           ]

    assert conn |> get(~p"/h/ai-governance/rss?sort=date") |> response(200) == body

    added = conn |> get(~p"/h/ai-governance/rss?sort=added") |> response(200)
    assert added =~ ~s(href="#{url(~p"/h/ai-governance/rss?sort=added")}" rel="self")
    assert tags(added, "guid") == quote_links([undated, older_quote, newer_quote])

    assert tags(added, "pubDate") == [
             "Wed, 11 Mar 2026 12:00:00 GMT",
             "Tue, 10 Mar 2026 12:00:00 GMT",
             "Mon, 09 Mar 2026 12:00:00 GMT"
           ]
  end

  test "an existing empty hall has a feed and an unknown hall returns 404", %{conn: conn} do
    hall_fixture(%{name: "empty-hall"})
    body = conn |> get(~p"/h/empty-hall/rss") |> response(200)

    assert body =~ "<channel>"
    refute body =~ "<item>"
    assert conn |> get(~p"/h/unknown-hall/rss") |> response(404) == "Hall not found."
  end

  test "statement feeds only include quotes linked to the requested statement", %{conn: conn} do
    statement = statement_fixture(%{title: "Privacy & public policy"})

    newest =
      insert_opinion(statement, %{
        content: "A newer quote",
        date: ~D[2025-11-19],
        inserted_at: ~N[2026-03-09 12:00:00]
      })

    older =
      insert_opinion(statement, %{
        content: "An older quote added later",
        date: ~D[2024-01-01],
        inserted_at: ~N[2026-03-10 12:00:00]
      })

    insert_opinion(statement, %{content: "Unsourced comment", source_text: nil})
    insert_opinion(statement_fixture(), %{content: "An unrelated quote"})

    path = ~p"/p/#{statement.slug}/rss"
    body = conn |> get(path) |> response(200)
    assert body =~ "<title>Privacy &amp; public policy</title>"
    assert body =~ "<link>#{url(~p"/p/#{statement.slug}")}</link>"
    assert tags(body, "guid") == quote_links([newest, older])
    assert conn |> get(~p"/p/#{statement.slug}/rss?sort=date") |> response(200) == body

    added = conn |> get(~p"/p/#{statement.slug}/rss?sort=added") |> response(200)
    assert tags(added, "guid") == quote_links([older, newest])

    assert tags(added, "pubDate") == [
             "Tue, 10 Mar 2026 12:00:00 GMT",
             "Mon, 09 Mar 2026 12:00:00 GMT"
           ]

    assert conn |> get(~p"/p/unknown-statement/rss") |> response(404) == "Statement not found."
  end

  test "statement pages advertise both sort modes for their quote feeds", %{conn: conn} do
    statement = statement_fixture()
    feed_url = url(~p"/p/#{statement.slug}/rss")

    document =
      conn |> get(~p"/p/#{statement.slug}") |> html_response(200) |> Floki.parse_document!()

    selector = ~s(head link[rel="alternate"][type="application/rss+xml"])

    assert Floki.attribute(document, selector, "href") == [
             feed_url,
             url(~p"/p/#{statement.slug}/rss?sort=added")
           ]

    assert document |> Floki.find(~s(a[href="#{feed_url}"])) |> Floki.text() =~ "Quotes RSS"
  end

  defp insert_opinion(statement, attrs) do
    quote = Repo.insert!(struct!(Opinion, Map.put_new(attrs, :source_text, "Source")))
    Repo.insert!(%OpinionStatement{statement_id: statement.id, opinion_id: quote.id})
    quote
  end

  defp tags(body, tag) do
    ~r/<#{tag}>([^<]+)<\/#{tag}>/
    |> Regex.scan(body, capture: :all_but_first)
    |> List.flatten()
  end

  defp quote_links(quotes), do: Enum.map(quotes, &url(~p"/c/#{&1.id}"))
end
