defmodule YouCongress.Reconsiderations.PublicResults do
  @moduledoc """
  Participation is public immediately. Show the overall results from three
  participants and only offer filters when every represented group has ten.
  Hiding all filters together avoids exposing a smaller group by subtraction.
  """
  alias YouCongress.Reconsiderations

  @overall_minimum 3
  @group_minimum 10

  def overall_minimum, do: @overall_minimum

  def for_page(page) do
    stats = Reconsiderations.result_stats(page)
    all = stats["all"]
    groups = Map.delete(all.counts, "all")

    cond do
      all.total_participants < @overall_minimum ->
        %{"all" => %{"total" => all.total_participants}}

      map_size(groups) > 1 and Enum.all?(groups, fn {_, count} -> count >= @group_minimum end) ->
        Map.new(stats, fn {name, group} -> {name, summary(group)} end)

      true ->
        %{"all" => summary(all)}
    end
  end

  defp summary(stats) do
    %{
      "total" => stats.total_participants,
      "percent" => stats.changed_percent,
      "statements" =>
        Map.new(stats.statements, fn row ->
          {to_string(row.statement_id), statement(row, stats.total_participants)}
        end)
    }
  end

  defp statement(%{total: total} = row, total) do
    %{
      "total" => row.total,
      "percent" => row.changed_percent,
      "transitions" =>
        Enum.map(row.transitions, fn t ->
          %{
            "before" => to_string(t.before_answer),
            "after" => to_string(t.after_answer),
            "count" => t.count,
            "percent" => t.percent
          }
        end)
    }
  end

  defp statement(_, _), do: nil
end
