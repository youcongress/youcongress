defmodule YouCongress.Reconsiderations.PublicOpinions do
  @moduledoc "Manage a participant's after-vote and its public statement opinion."

  import Ecto.Query

  alias YouCongress.Accounts.User
  alias YouCongress.Opinions
  alias YouCongress.Reconsiderations.Response
  alias YouCongress.Repo
  alias YouCongress.Votes.Vote

  def recent_by_statement(reconsideration_id, statement_ids) do
    ranked = ranked_participant_votes(reconsideration_id, statement_ids)

    from(v in Vote,
      join: r in subquery(ranked),
      on: r.id == v.id and r.position <= 5,
      order_by: r.position,
      preload: [:author, :opinion]
    )
    |> Repo.all()
    |> Enum.group_by(& &1.statement_id)
  end

  defp ranked_participant_votes(reconsideration_id, statement_ids) do
    from v in Vote,
      join: o in assoc(v, :opinion),
      join: u in User,
      on: u.author_id == v.author_id,
      join: r in Response,
      on:
        r.reconsideration_id == ^reconsideration_id and r.statement_id == v.statement_id and
          r.author_id == v.author_id,
      where:
        v.statement_id in ^statement_ids and v.direct and not v.twin and not o.twin and
          o.author_id == v.author_id and is_nil(o.source_url) and is_nil(o.source_text) and
          (v.origin == "self_cast" or u.id == o.user_id),
      windows: [
        recent: [partition_by: v.statement_id, order_by: [desc: o.inserted_at, desc: o.id]]
      ],
      select: %{id: v.id, position: over(row_number(), :recent)}
  end

  def create(%User{} = user, statement_id, comment) do
    case Opinions.create_opinion(%{
           user_id: user.id,
           author_id: user.author_id,
           statement_id: statement_id,
           content: comment,
           twin: false,
           verification_status: :endorsed
         }) do
      {:ok, %{opinion: opinion}} ->
        {:ok, opinion}

      {:error, :opinion, changeset, _changes} ->
        {:error, {:invalid_opinion, statement_id, changeset}}

      error ->
        error
    end
  end
end
