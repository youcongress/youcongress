defmodule YouCongress.Privacy.VotingConsent do
  @moduledoc "Explicit, versioned consent for private voting, Reconsider and Council delegations."
  import Ecto.Query
  alias YouCongress.Accounts.User
  alias YouCongress.Privacy.VotingConsentReceipt
  alias YouCongress.{Accounts, Repo, Votes}

  @previous_statement "I explicitly consent to YouCongress storing and using my private votes and Reconsider responses, which may reveal political opinions, to record my choices and calculate voting results and before-and-after comparisons. I can withdraw this consent in Settings."
  @council_version "private-voting-and-council-2026-12-05"
  @council_statement "I explicitly consent to YouCongress storing and using my private votes, Reconsider answers and My Council delegations, which may reveal political opinions, to record my choices, calculate delegated votes and results, and compare before-and-after answers. I can withdraw consent in Settings."

  @version "private-voting-and-council-2026-12-12"
  @statement "I consent to YouCongress recording my private votes, Reconsider answers and My Council delegations. These choices may reveal my political opinions. YouCongress uses them to calculate delegated votes, tally results and compare before-and-after answers. I can withdraw consent in Settings."

  def version, do: @version
  def statement, do: @statement

  def accepted?(%User{voting_consented_at: %NaiveDateTime{}, voting_consent_version: version}),
    do: version in [@version, @council_version]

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

      if accepted?(user) do
        case fun.() do
          {:error, reason} -> Repo.rollback(reason)
          result -> result
        end
      else
        # No writes have run. A rollback here would also abort an enclosing
        # vote transaction when a refresh skips a follower without consent.
        {:error, :voting_consent_required}
      end
    end)
    |> unwrap()
  end

  def with_consent(_, _fun), do: {:error, :voting_consent_required}

  # Internal Council APIs also accept authors without accounts. Resolve account
  # owners from the database, including callers carrying only an author_id.
  def with_author_consent(author_id, fun) do
    case author_id && Accounts.get_user_by_author_id(author_id) do
      %User{} = user -> with_consent(user, fun)
      _ -> fun.()
    end
  end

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

      erase_council_delegations(user)

      # Erase response snapshots without restoring an earlier private vote.
      page_ids = YouCongress.Reconsiderations.erase_private_participation(user)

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

      updated =
        user
        |> Ecto.Changeset.change(voting_consented_at: nil, voting_consent_version: nil)
        |> Repo.update!()

      {updated, page_ids}
    end)
    |> case do
      {:ok, {user, page_ids}} ->
        Enum.each(page_ids, &YouCongress.Reconsiderations.Updates.results_changed/1)
        {:ok, user}

      error ->
        error
    end
  end

  defp erase_council_delegations(user) do
    alias YouCongress.Councils.{Council, List, PeopleList}

    Repo.one!(
      from a in YouCongress.Authors.Author,
        where: a.id == ^user.author_id,
        lock: "FOR NO KEY UPDATE"
    )

    councils = from c in Council, where: c.author_id == ^user.author_id
    Repo.all(from c in councils, lock: "FOR UPDATE")

    assignments =
      from l in List,
        join: c in Council,
        on: c.id == l.council_id,
        where: c.author_id == ^user.author_id

    # Public lists remain independently published content. Private lists used
    # for delegation, including their notes, are part of the withdrawn choices.
    private_ids =
      Repo.all(
        from [l, c] in assignments,
          join: p in PeopleList,
          on: p.id == l.people_list_id,
          where: p.author_id == ^user.author_id and not p.public,
          select: p.id
      )

    Repo.delete_all(
      from d in YouCongress.Delegations.Delegation,
        where: d.deleguee_id == ^user.author_id
    )

    Repo.delete_all(assignments)
    Repo.delete_all(from p in PeopleList, where: p.id in ^private_ids)
    Repo.delete_all(councils)
  end

  defp lock_user(id), do: Repo.one!(from u in User, where: u.id == ^id, lock: "FOR UPDATE")

  defp receipt(user, action) do
    previous =
      if action == "withdrawn" do
        Repo.one(
          from r in VotingConsentReceipt,
            where:
              r.user_id == ^user.id and r.action == "accepted" and
                r.version == ^user.voting_consent_version,
            order_by: [desc: r.id],
            limit: 1
        )
      end

    statement =
      cond do
        previous ->
          previous.statement

        action == "withdrawn" && user.voting_consent_version == "private-voting-2026-12-04" ->
          @previous_statement

        action == "withdrawn" && user.voting_consent_version == @council_version ->
          @council_statement

        true ->
          @statement
      end

    Repo.insert!(%VotingConsentReceipt{
      user_id: user.id,
      action: action,
      version: if(action == "withdrawn", do: user.voting_consent_version, else: @version),
      statement: statement
    })
  end

  defp value(attrs, key), do: Map.get(attrs, key) || Map.get(attrs, to_string(key))
  defp unwrap({:ok, result}), do: result
  defp unwrap({:error, reason}), do: {:error, reason}
end
