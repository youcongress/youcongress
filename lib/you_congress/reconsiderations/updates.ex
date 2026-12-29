defmodule YouCongress.Reconsiderations.Updates do
  @moduledoc "Signal changes after successful writes without broadcasting answers or receipts."
  import Ecto.Query
  alias Phoenix.PubSub
  alias YouCongress.Reconsiderations.Response
  alias YouCongress.Repo

  def subscribe(id, manager?) do
    PubSub.subscribe(YouCongress.PubSub, "reconsider:#{id}")
    if manager?, do: PubSub.subscribe(YouCongress.PubSub, "reconsider:activity:#{id}")
  end

  def activity_changed(id) do
    PubSub.broadcast(YouCongress.PubSub, "reconsider:activity:#{id}", :activity_changed)
  end

  def verification_changed(nil), do: :ok

  def verification_changed(author_id) do
    from(r in Response,
      where: r.author_id == ^author_id,
      distinct: true,
      select: r.reconsideration_id
    )
    |> Repo.all(log: false)
    |> Enum.each(&results_changed/1)
  end

  def results_deleted({:ok, version} = result, id) do
    PubSub.broadcast(YouCongress.PubSub, "reconsider:#{id}", {:results_deleted, version})
    result
  end

  def results_deleted(error, _id), do: error

  def results_changed({:ok, _} = result, id) do
    results_changed(id)
    result
  end

  def results_changed(error, _id), do: error

  def results_changed(id) do
    PubSub.broadcast(YouCongress.PubSub, "reconsider:#{id}", :results_changed)
  end
end
