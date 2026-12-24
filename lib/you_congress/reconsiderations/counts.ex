defmodule YouCongress.Reconsiderations.Counts do
  @moduledoc "Aggregate counts only. There are no visitor IDs, timestamps or individual event records."
  import Ecto.Query
  alias YouCongress.Repo
  require Logger

  @stages ~w(visit started completed sign_in signed_in saved)

  def increment(page_id, stage) when stage in @stages do
    Repo.insert_all(
      "reconsideration_counts",
      [%{reconsideration_id: page_id, stage: stage, total: 1}],
      conflict_target: [:reconsideration_id, :stage],
      on_conflict: [inc: [total: 1]]
    )

    :ok
  rescue
    error in [Postgrex.Error, DBConnection.ConnectionError] ->
      Logger.warning("Failed to count Reconsider activity: #{inspect(error.__struct__)}")
      :error
  end

  def totals(page_id) do
    from(c in "reconsideration_counts",
      where: c.reconsideration_id == ^page_id,
      select: {c.stage, c.total}
    )
    |> Repo.all()
    |> Map.new()
  end
end
