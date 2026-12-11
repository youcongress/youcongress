defmodule YouCongress.Reconsiderations.PublicOpinions do
  @moduledoc "Manage a participant's after-vote and its public statement opinion."

  import Ecto.Query

  alias YouCongress.Accounts.User
  alias YouCongress.Opinions
  alias YouCongress.Opinions.Opinion
  alias YouCongress.Privacy.VotingConsent
  alias YouCongress.Reconsiderations.Response
  alias YouCongress.{Repo, Votes}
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

  def existing_by_statement(statement_ids, user) do
    Votes.list_votes(
      author_ids: [user.author_id],
      statement_ids: statement_ids,
      direct: true,
      without_opinion: false,
      preload: [:opinion]
    )
    |> Map.new(&{&1.statement_id, &1})
  end

  def editable_comment(%Vote{
        direct: true,
        author_id: id,
        opinion: %Opinion{author_id: id, twin: false} = opinion
      }) do
    unless Opinion.quote?(opinion), do: opinion.content
  end

  def editable_comment(_), do: nil

  def publish(%User{} = user, %Response{} = response, content, previous)
      when is_binary(content) do
    with_current_response(user, response, previous, fn saved, vote ->
      with {:ok, opinion} <- save_comment(vote, user, String.trim(content)) do
        attrs = %{
          author_id: user.author_id,
          statement_id: saved.statement_id,
          answer: saved.after_answer,
          opinion_id: opinion.id,
          direct: true,
          twin: false
        }

        if vote, do: Votes.update_vote(user, vote, attrs), else: Votes.create_vote(user, attrs)
      end
    end)
  end

  def delete(%User{} = user, %Response{} = response, previous) do
    with_current_response(user, response, previous, fn saved, vote ->
      if editable_comment(vote) do
        # Detach the vote first because deleting its opinion cascades to linked votes.
        with {:ok, private_vote} <-
               Votes.update_vote(user, vote, %{answer: saved.after_answer, opinion_id: nil}),
             {_count, nil} <- Opinions.delete_opinion_and_descendants(vote.opinion) do
          saved
          |> Response.changeset(%{
            cast_vote_id: private_vote.id,
            cast_vote_revision: private_vote.revision,
            cast_vote_updated_at: private_vote.updated_at,
            previous_vote: if(saved.cast_vote_id == private_vote.id, do: saved.previous_vote)
          })
          |> Repo.update()
        end
      else
        {:error, :no_public_opinion}
      end
    end)
  end

  defp with_current_response(user, response, previous, fun) do
    VotingConsent.with_consent(user, fn ->
      vote =
        Repo.one(
          from v in Vote,
            where: v.author_id == ^user.author_id and v.statement_id == ^response.statement_id,
            lock: "FOR UPDATE"
        )

      # Use the same user and vote lock order as response removal.
      saved =
        Repo.one(
          from r in Response,
            where:
              r.id == ^response.id and r.author_id == ^user.author_id and
                r.statement_id == ^response.statement_id and
                r.reconsideration_id == ^response.reconsideration_id,
            lock: "FOR UPDATE"
        )

      vote = Repo.preload(vote, opinion: from(o in Opinion, lock: "FOR UPDATE"))

      with %Response{} <- saved,
           true <- public_state(vote) == public_state(previous) do
        fun.(saved, vote)
      else
        nil -> {:error, :not_submitted}
        false -> {:error, :opinion_changed}
      end
    end)
  end

  defp public_state(%Vote{direct: true, opinion: %Opinion{} = opinion} = vote),
    do: {vote.id, vote.revision, opinion.id, opinion.content}

  defp public_state(_), do: nil

  defp save_comment(_vote, _user, ""), do: {:error, :blank}

  defp save_comment(vote, user, content) do
    if editable_comment(vote) do
      Opinions.update_opinion_from_user(vote.opinion, %{content: content}, actor_user: user)
    else
      case Opinions.create_opinion(%{
             user_id: user.id,
             author_id: user.author_id,
             content: content,
             twin: false,
             verification_status: :endorsed
           }) do
        {:ok, %{opinion: opinion}} -> {:ok, opinion}
        {:error, _step, changeset, _changes} -> {:error, changeset}
        error -> error
      end
    end
  end
end
