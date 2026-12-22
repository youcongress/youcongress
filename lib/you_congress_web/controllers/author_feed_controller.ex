defmodule YouCongressWeb.AuthorFeedController do
  use YouCongressWeb, :controller

  alias YouCongress.Authors
  alias YouCongress.Opinions
  alias YouCongressWeb.SEO

  @feed_limit 50

  # Every interpolated value is XML-escaped or formatted from a stored timestamp.
  # sobelow_skip ["XSS.SendResp"]
  def show(conn, _params) do
    case find_author(conn.path_params) do
      nil ->
        conn |> put_status(:not_found) |> text("Author not found.")

      author ->
        conn
        |> put_resp_content_type("application/rss+xml")
        |> put_resp_header("x-content-type-options", "nosniff")
        |> send_resp(200, feed(author))
    end
  end

  defp find_author(%{"username" => username}), do: Authors.get_author_by(username: username)

  defp find_author(%{"twitter_username" => username}),
    do: Authors.get_author_by(twitter_username: username)

  defp find_author(%{"id" => id}) do
    case Integer.parse(id) do
      {id, ""} when id in 1..9_223_372_036_854_775_807 -> Authors.get_author_by(id: id)
      _ -> nil
    end
  end

  defp feed(author) do
    profile_url = SEO.author_url(author)
    name = author.name || author.username || author.twitter_username || "Anonymous user"

    opinions =
      Opinions.list_opinions(
        author_ids: [author.id],
        twin: false,
        order_by: [desc: :inserted_at, desc: :id],
        limit: @feed_limit
      )

    [
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">
        <channel>
          <title>#{xml_escape(name)} on YouCongress</title>
          <link>#{xml_escape(profile_url)}</link>
          <description>Latest quotes and comments on YouCongress.</description>
          <atom:link href="#{xml_escape(profile_url <> "/rss")}" rel="self" type="application/rss+xml" />
      """,
      Enum.map(opinions, &item/1),
      "  </channel>\n</rss>\n"
    ]
  end

  defp item(opinion) do
    link = xml_escape(url(~p"/c/#{opinion.id}"))
    title = opinion.content |> SEO.truncate(100) |> xml_escape()
    pub_date = Calendar.strftime(opinion.inserted_at, "%a, %d %b %Y %H:%M:%S GMT")

    # RSS readers can render descriptions as HTML. Encode the opinion as plain text in that HTML.
    description = opinion.content |> xml_escape() |> xml_escape()

    """
        <item>
          <title>#{title}</title>
          <link>#{link}</link>
          <guid>#{link}</guid>
          <pubDate>#{pub_date}</pubDate>
          <description>#{description}</description>
        </item>
    """
  end

  defp xml_escape(value) do
    value
    |> String.replace(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x{FFFE}\x{FFFF}]/u, "")
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
  end
end
