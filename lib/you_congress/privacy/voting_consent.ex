defmodule YouCongress.Privacy.VotingConsent do
  @moduledoc "Explicit, versioned consent for private votes and Reconsider responses."
  import Ecto.Query
  alias YouCongress.Accounts.User
  alias YouCongress.Privacy.VotingConsentReceipt
  alias YouCongress.{Accounts, Repo, Votes}

  @version "private-voting-2026-12-04"
  @statement "I explicitly consent to YouCongress storing and using my private votes and Reconsider responses, which may reveal political opinions, to record my choices and calculate voting results and before-and-after comparisons. I can withdraw this consent in Settings."

  def version, do: @version
  def statement, do: @statement

  def accepted?(%User{voting_consented_at: %NaiveDateTime{}, voting_consent_version: @version}),
    do: true

  def accepted?(_), do: false

  def accept(%User{id: id}, true, @version) do
    Repo.transaction(fn ->
      user = lock_user(id)

      unless Accounts.adult_confirmed?(user) && Accounts.sign_up_complete?(user),
        do: Repo.rollback(:account_incomplete)

      if accepted?(user) do
        user
      else
        receipt(user, "accepted")

        user
        |> Ecto.Changeset.change(
          voting_consented_at: NaiveDateTime.utc_now() |> NaiveDateTime.truncate(:second),
          voting_consent_version: @version
        )
        |> Repo.update!()
      end
    end)
  end

  def accept(_user, _choice, _version), do: {:error, :consent_required}

  # Serialize participation and withdrawal on the same user row. A stale socket
  # or API credential cannot write a private choice after withdrawal completes.
  def with_consent(%User{id: id}, fun) do
    Repo.transaction(fn ->
      user = lock_user(id)
      unless accepted?(user), do: Repo.rollback(:voting_consent_required)

      case fun.() do
        {:error, reason} -> Repo.rollback(reason)
        result -> result
      end
    end)
    |> unwrap()
  end

  def with_consent(_, _fun), do: {:error, :voting_consent_required}

  def with_private_vote_consent(attrs, vote, fun) do
    author_id = value(attrs, :author_id) || (vote && vote.author_id)
    user = author_id && Accounts.get_user_by_author_id(author_id)

    if user do
      Repo.transaction(fn ->
        user = lock_user(user.id)
        current = vote && Repo.get(Votes.Vote, vote.id)

        opinion_id =
          Map.get(attrs, :opinion_id, Map.get(attrs, "opinion_id", current && current.opinion_id))

        if opinion_id in [nil, ""] && !accepted?(user),
          do: Repo.rollback(:voting_consent_required)

        case fun.() do
          {:error, reason} -> Repo.rollback(reason)
          result -> result
        end
      end)
      |> unwrap()
    else
      fun.()
    end
  end

  def withdraw(%User{id: id}) do
    Repo.transaction(fn ->
      user = lock_user(id)

      # Erase response snapshots without restoring an earlier private vote.
      YouCongress.Reconsiderations.erase_private_participation(user)

      # Private rows are not Council evidence. Do not use ordinary vote deletion,
      # which restores a delegated projection as a convenience for normal clearing.
      Repo.delete_all(
        from v in Votes.Vote, where: v.author_id == ^user.author_id and is_nil(v.opinion_id)
      )

      Repo.delete_all(
        from p in YouCongress.PendingActions.PendingRegistrationAction, where: p.user_id == ^id
      )

      Repo.delete_all(
        from d in YouCongress.Councils.Decision, where: d.author_id == ^user.author_id
      )

      if user.voting_consented_at, do: receipt(user, "withdrawn")

      user
      |> Ecto.Changeset.change(voting_consented_at: nil, voting_consent_version: nil)
      |> Repo.update!()
    end)
  end

  defp lock_user(id), do: Repo.one!(from u in User, where: u.id == ^id, lock: "FOR UPDATE")

  defp receipt(user, action) do
    Repo.insert!(%VotingConsentReceipt{
      user_id: user.id,
      action: action,
      version: @version,
      statement: @statement
    })
  end

  defp value(attrs, key), do: Map.get(attrs, key) || Map.get(attrs, to_string(key))
  defp unwrap({:ok, result}), do: result
  defp unwrap({:error, reason}), do: {:error, reason}
end
