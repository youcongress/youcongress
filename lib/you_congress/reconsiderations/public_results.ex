defmodule YouCongress.Reconsiderations.PublicResults do
  @moduledoc """
  Serve the same batched results to managers, guests and account holders.
  Retain the last disclosure for each metric even when the next batch
  suppresses it, so a later comparison still has a baseline.
  """
  import Ecto.Query
  alias YouCongress.{Reconsiderations, Repo}

  @minimum 10

  def for_page(page) do
    {:ok, results} = Repo.transaction(fn -> snapshot(page) end, log: false)
    results
  end

  defp snapshot(page) do
    table = "reconsideration_published_results"

    Repo.insert_all(table, [%{reconsideration_id: page.id, results: %{}}],
      on_conflict: :nothing,
      log: false
    )

    query = from p in table, where: p.reconsideration_id == ^page.id
    stored = Repo.one!(from(p in query, select: p.results, lock: "FOR UPDATE"), log: false)
    previous = stored["visible"] || %{}
    history = stored["history"] || %{}
    stats = Reconsiderations.stats(page)
    total = stats.total_participants
    last = get_in(previous, ["all", "total"]) || 0

    cond do
      total < @minimum ->
        %{}

      abs(total - last) < @minimum ->
        previous

      true ->
        visible = publish(page, stats, history)
        updated = %{"visible" => visible, "history" => remember(history, visible)}
        Repo.update_all(query, [set: [results: updated]], log: false)
        visible
    end
  end

  # Never expose just a subset of a breakdown. Subtracting the visible
  # segments from the overall result could isolate a hidden minority.
  defp publish(page, all, history) do
    groups = Map.delete(all.counts, "all")
    overall = %{"all" => summary(all, history["all"])}

    if map_size(groups) > 1 and safe_groups?(groups, history) do
      segments = Map.new(groups, fn {name, _} -> {name, Reconsiderations.stats(page, name)} end)

      if Enum.all?(segments, fn {_, stats} -> stats.counts == all.counts end) do
        summaries =
          Map.new(segments, fn {name, stats} -> {name, summary(stats, history[name])} end)

        Map.merge(overall, mask_breakdowns(summaries, overall["all"]))
      else
        overall
      end
    else
      overall
    end
  end

  defp safe_groups?(groups, history) do
    Enum.all?(groups, fn {name, n} ->
      n >= @minimum and safe?(n, history[name]["total"])
    end)
  end

  defp mask_breakdowns(groups, all) do
    summaries = [all | Map.values(groups)]
    show_split = Enum.all?(summaries, & &1["changed"])

    Map.new(groups, fn {name, group} ->
      statements =
        Map.new(group["statements"], fn {id, row} ->
          {id, if(Enum.all?(summaries, & &1["statements"][id]), do: row)}
        end)

      group = if show_split, do: group, else: Map.drop(group, ["changed", "unchanged", "percent"])
      {name, Map.put(group, "statements", statements)}
    end)
  end

  defp summary(stats, prior) do
    statements =
      Map.new(stats.statements, fn row ->
        id = to_string(row.statement_id)
        {id, statement(row, stats.total_participants, prior["statements"][id])}
      end)

    base = %{"total" => stats.total_participants, "statements" => statements}

    if safe?(stats.changed_participants, prior["changed"]) and
         safe?(stats.unchanged_participants, prior["unchanged"]) do
      Map.merge(base, %{
        "percent" => stats.changed_percent,
        "changed" => stats.changed_participants,
        "unchanged" => stats.unchanged_participants
      })
    else
      base
    end
  end

  defp safe?(n, previous) do
    difference = abs(n - (previous || 0))
    (n == 0 or n >= @minimum) and (difference == 0 or difference >= @minimum)
  end

  defp statement(row, total, prior) do
    old = Map.new(prior["transitions"] || [], fn t -> {{t["before"], t["after"]}, t["count"]} end)

    transitions =
      Enum.map(row.transitions, fn t ->
        %{
          "before" => to_string(t.before_answer),
          "after" => to_string(t.after_answer),
          "count" => t.count,
          "percent" => t.percent
        }
      end)

    if row.total == total and
         Enum.all?(transitions, fn t ->
           safe?(t["count"], old[{t["before"], t["after"]}])
         end) do
      %{"total" => row.total, "percent" => row.changed_percent, "transitions" => transitions}
    end
  end

  defp remember(history, visible) do
    Map.merge(history, visible, fn _, old, new ->
      rows = Map.reject(new["statements"], fn {_, row} -> is_nil(row) end)
      Map.merge(old, %{new | "statements" => Map.merge(old["statements"], rows)})
    end)
  end
end
