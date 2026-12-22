defmodule YouCongressWeb.QuoteFeedController do
  use YouCongressWeb, :controller

  alias YouCongress.Halls
  alias YouCongress.Opinions
  alias YouCongress.Statements
  alias YouCongress.Tools.StringUtils
  alias YouCongressWeb.RSS
  alias YouCongressWeb.SEO

  @feed_limit 50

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

        send_quotes(conn, channel, params["sort"], hall_name: hall.name)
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

        send_quotes(conn, channel, params["sort"], statement_ids: [statement.id])
    end
  end

  defp send_quotes(conn, channel, sort, filters) do
    {channel, order} =
      case sort do
        "added" ->
          {%{channel | feed_url: channel.feed_url <> "?sort=added"},
           [desc: :inserted_at, desc: :id]}

        _ ->
          {channel, [desc_nulls_last: :date, desc: :id]}
      end

    items =
      filters
      |> Keyword.merge(only_quotes: true, twin: false, order_by: order, limit: @feed_limit)
      |> Opinions.list_opinions()
      |> Enum.map(&item(&1, sort))

    RSS.send_feed(conn, channel, items)
  end

  defp item(opinion, sort) do
    %{
      title: SEO.truncate(opinion.content, 100),
      link: url(~p"/c/#{opinion.id}"),
      published_at: published_at(opinion, sort),
      description: opinion.content
    }
  end

  defp published_at(opinion, "added"), do: opinion.inserted_at
  defp published_at(%{date: nil}, _sort), do: nil
  defp published_at(%{date: date}, _sort), do: NaiveDateTime.new!(date, ~T[00:00:00])
end
