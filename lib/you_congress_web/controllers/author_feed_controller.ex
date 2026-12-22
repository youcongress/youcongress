defmodule YouCongressWeb.AuthorFeedController do
  use YouCongressWeb, :controller

  alias YouCongress.Authors
  alias YouCongress.Opinions
  alias YouCongressWeb.RSS
  alias YouCongressWeb.SEO

  @feed_limit 50

  def show(conn, _params) do
    case find_author(conn.path_params) do
      nil ->
        conn |> put_status(:not_found) |> text("Author not found.")

      author ->
        RSS.send_feed(conn, channel(author), items(author))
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

  defp channel(author) do
    profile_url = SEO.author_url(author)
    name = author.name || author.username || author.twitter_username || "Anonymous user"

    %{
      title: "#{name} on YouCongress",
      link: profile_url,
      feed_url: profile_url <> "/rss",
      description: "Latest quotes and comments on YouCongress."
    }
  end

  defp items(author) do
    [
      author_ids: [author.id],
      twin: false,
      order_by: [desc: :inserted_at, desc: :id],
      limit: @feed_limit
    ]
    |> Opinions.list_opinions()
    |> Enum.map(fn opinion ->
      %{
        title: SEO.truncate(opinion.content, 100),
        link: url(~p"/c/#{opinion.id}"),
        published_at: opinion.inserted_at,
        description: opinion.content
      }
    end)
  end
end
