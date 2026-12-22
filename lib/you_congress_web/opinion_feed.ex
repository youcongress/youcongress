defmodule YouCongressWeb.OpinionFeed do
  @moduledoc """
  Builds RSS feeds of public opinions with a choice of publication date.
  """

  use YouCongressWeb, :verified_routes

  alias YouCongress.Opinions
  alias YouCongressWeb.RSS
  alias YouCongressWeb.SEO

  @feed_limit 50

  def send_feed(conn, channel, sort, filters) do
    {channel, order} =
      case sort do
        "added" ->
          {%{channel | feed_url: added_url(channel.feed_url)}, [desc: :inserted_at, desc: :id]}

        _ ->
          {channel, [desc_nulls_last: :date, desc: :id]}
      end

    items =
      filters
      |> Keyword.merge(twin: false, order_by: order, limit: @feed_limit)
      |> Opinions.list_opinions()
      |> Enum.map(&item(&1, sort))

    RSS.send_feed(conn, channel, items)
  end

  def added_url(feed_url), do: feed_url <> "?sort=added"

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
