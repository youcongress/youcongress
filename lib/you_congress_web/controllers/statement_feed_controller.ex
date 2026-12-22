defmodule YouCongressWeb.StatementFeedController do
  use YouCongressWeb, :controller

  alias YouCongress.Statements
  alias YouCongressWeb.RSS

  @feed_limit 50

  def index(conn, _params) do
    channel = %{
      title: "Statements on YouCongress",
      link: url(~p"/explore"),
      feed_url: url(~p"/statements/rss"),
      description: "Latest policy proposals and claims on YouCongress."
    }

    statements =
      Statements.list_statements(order: :inserted_at_desc, limit: @feed_limit, has_slug: true)

    RSS.send_feed(conn, channel, Enum.map(statements, &item/1))
  end

  defp item(statement) do
    %{
      title: statement.title,
      link: url(~p"/p/#{statement.slug}"),
      guid: "urn:youcongress:statement:#{statement.id}",
      published_at: statement.inserted_at
    }
  end
end
