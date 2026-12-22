defmodule YouCongressWeb.QuoteFeedController do
  use YouCongressWeb, :controller

  alias YouCongress.Halls
  alias YouCongress.Statements
  alias YouCongress.Tools.StringUtils
  alias YouCongressWeb.OpinionFeed

  def hall(conn, %{"hall" => name} = params) do
    case Halls.get_by_name(name) do
      nil ->
        conn |> put_status(:not_found) |> text("Hall not found.")

      hall ->
        title = StringUtils.titleize_hall(hall.name)

        channel = %{
          title: "#{title} quotes on YouCongress",
          link: url(~p"/h/#{hall.name}"),
          feed_url: url(~p"/h/#{hall.name}/rss"),
          description: "Sourced quotes on #{title} from YouCongress."
        }

        OpinionFeed.send_feed(conn, channel, params["sort"],
          hall_name: hall.name,
          only_quotes: true
        )
    end
  end

  def statement(conn, %{"slug" => slug} = params) do
    case Statements.get_by(slug: slug) do
      nil ->
        conn |> put_status(:not_found) |> text("Statement not found.")

      statement ->
        channel = %{
          title: statement.title,
          link: url(~p"/p/#{statement.slug}"),
          feed_url: url(~p"/p/#{statement.slug}/rss"),
          description: "Sourced quotes linked to this statement on YouCongress."
        }

        OpinionFeed.send_feed(conn, channel, params["sort"],
          statement_ids: [statement.id],
          only_quotes: true
        )
    end
  end
end
