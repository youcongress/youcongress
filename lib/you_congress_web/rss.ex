defmodule YouCongressWeb.RSS do
  @moduledoc """
  Renders public RSS feeds from channel metadata and plain-text items.
  """

  import Plug.Conn

  # Text and URLs are XML-escaped, and descriptions are encoded as plain text in HTML.
  # sobelow_skip ["XSS.SendResp"]
  def send_feed(conn, channel, items) do
    body = [
      """
      <?xml version="1.0" encoding="UTF-8"?>
      <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom">
        <channel>
          <title>#{xml_escape(channel.title)}</title>
          <link>#{xml_escape(channel.link)}</link>
          <description>#{xml_escape(channel.description)}</description>
          <atom:link href="#{xml_escape(channel.feed_url)}" rel="self" type="application/rss+xml" />
      """,
      Enum.map(items, &render_item/1),
      "  </channel>\n</rss>\n"
    ]

    conn
    |> put_resp_content_type("application/rss+xml")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> send_resp(200, body)
  end

  defp render_item(item) do
    [
      """
          <item>
            <title>#{xml_escape(item.title)}</title>
            <link>#{xml_escape(item.link)}</link>
            #{guid(item)}
      """,
      pub_date(item.published_at),
      description(item),
      "    </item>\n"
    ]
  end

  defp guid(%{guid: guid}), do: ~s(<guid isPermaLink="false">#{xml_escape(guid)}</guid>)
  defp guid(%{link: link}), do: "<guid>#{xml_escape(link)}</guid>"

  defp pub_date(nil), do: ""

  defp pub_date(timestamp) do
    date = Calendar.strftime(timestamp, "%a, %d %b %Y %H:%M:%S GMT")
    "      <pubDate>#{date}</pubDate>\n"
  end

  defp description(%{description: content}) do
    escaped = content |> xml_escape() |> xml_escape()
    "      <description>#{escaped}</description>\n"
  end

  defp description(_item), do: ""

  defp xml_escape(value) do
    value
    |> String.replace(~r/[\x00-\x08\x0B\x0C\x0E-\x1F\x{FFFE}\x{FFFF}]/u, "")
    |> Phoenix.HTML.html_escape()
    |> Phoenix.HTML.safe_to_string()
  end
end
