defmodule YouCongress.Reconsiderations do
  @moduledoc """
  Creator-led before-and-after voting experiences.

  A signed-in participant's current position continues to live in `votes`. This context stores the
  self-reported before/after pair used for campaign results.
  """

  import Ecto.Query, warn: false

  alias YouCongress.Accounts.User
  alias YouCongress.Accounts.Permissions
  alias YouCongress.Authors
  alias YouCongress.Authors.Author
  alias YouCongress.Councils
  alias YouCongress.Opinions
  alias YouCongress.Opinions.Opinion

  alias YouCongress.Reconsiderations.{
    Delegate,
    DelegateSelection,
    Guest,
    PublicOpinions,
    Reconsideration,
    ReconsiderationStatement,
    Response,
    Updates
  }

  alias YouCongress.Repo
  alias YouCongress.Statements.Statement
  alias YouCongress.Votes
  alias YouCongress.WikipediaUrl
  alias YouCongress.Workers.ReconsiderationCreatedNotificationWorker
  alias YouCongressWeb.Endpoint

  @answers [:for, :against, :abstain]

  def get_reconsideration_by_slug!(slug) do
    Reconsideration
    |> Repo.get_by!(slug: slug, published: true)
    |> preload_experience()
  end

  def get_reconsideration_by_username_and_slug!(username, slug) do
    username = String.downcase(username)

    Reconsideration
    |> join(:inner, [reconsideration], creator in assoc(reconsideration, :creator))
    |> where(
      [reconsideration, creator],
      reconsideration.slug == ^slug and reconsideration.published == true and
        fragment("lower(?)", creator.username) == ^username
    )
    |> Repo.one!()
    |> preload_experience()
  end

  def get_reconsideration!(id) do
    Reconsideration
    |> Repo.get!(id)
    |> preload_experience()
  end

  @list_page_size 25

  def list_created_reconsiderations(user, page \\ 1)

  def list_created_reconsiderations(%User{} = user, page) do
    query = created_reconsiderations_query(user)
    total = Repo.aggregate(query, :count)
    total_pages = max(div(total + @list_page_size - 1, @list_page_size), 1)
    page = (normalize_id(page) || 1) |> max(1) |> min(total_pages)

    records =
      query
      |> order_by([r], desc: r.inserted_at, desc: r.id)
      |> limit(@list_page_size)
      |> offset(^((page - 1) * @list_page_size))
      |> preload([:creator, :group])
      |> Repo.all()

    %{records: records, page: page, total_pages: total_pages, total: total}
  end

  def list_created_reconsiderations(_, _), do: {:error, :forbidden}

  defp created_reconsiderations_query(%User{role: "admin"}), do: Reconsideration

  defp created_reconsiderations_query(%User{author_id: nil}) do
    from r in Reconsideration, where: false
  end

  defp created_reconsiderations_query(%User{author_id: author_id}) do
    from r in Reconsideration, where: r.creator_id == ^author_id
  end

  def update_group(%User{role: "admin"}, reconsideration_id, group_id) do
    case maybe_get(Reconsideration, normalize_id(reconsideration_id)) do
      nil ->
        {:error, :not_found}

      reconsideration ->
        reconsideration
        |> Ecto.Changeset.cast(%{group_id: group_id}, [:group_id])
        |> Ecto.Changeset.foreign_key_constraint(:group_id)
        |> Repo.update()
    end
  end

  def update_group(_, _, _), do: {:error, :forbidden}

  @doc "Clear only this page's results, leaving independent votes, opinions and Councils intact."
  def delete_all_results(%User{role: "admin", id: id}, %Reconsideration{} = page) do
    Repo.transaction(fn ->
      unless Repo.exists?(from u in User, where: u.id == ^id and u.role == "admin"),
        do: Repo.rollback(:forbidden)

      current =
        from r in Reconsideration,
          where: r.id == ^page.id and r.results_version == ^page.results_version

      # Serialize resets with submissions and reject a second, stale confirmation.
      case Repo.update_all(current, inc: [results_version: 1]) do
        {0, _} -> Repo.rollback(:stale_results)
        {1, _} -> :ok
      end

      for source <- [
            Response,
            DelegateSelection,
            "reconsideration_guest_totals",
            "reconsideration_published_results"
          ] do
        Repo.delete_all(from r in source, where: r.reconsideration_id == ^page.id)
      end

      page.results_version + 1
    end)
    |> Updates.results_deleted(page.id)
  end

  def delete_all_results(_, _), do: {:error, :forbidden}

  # Shared locks allow concurrent submissions, but keep a reset from splitting
  # an account submission or receipt redemption across two sets of results.
  def results_version(id) do
    query = from r in Reconsideration, where: r.id == ^id, select: r.results_version
    query = if Repo.in_transaction?(), do: lock(query, "FOR SHARE"), else: query
    Repo.one(query, log: false)
  end

  def lock_results!(id, version) do
    if results_version(id) != version, do: Repo.rollback(:stale_results)
  end

  def change_reconsideration(%Reconsideration{} = reconsideration, attrs \\ %{}) do
    Reconsideration.changeset(reconsideration, attrs)
  end

  def create_from_refs(%User{} = user, attrs) do
    with {:ok, statements} <- resolve_statement_refs(attrs["statement_refs"]),
         {:ok, delegates} <- resolve_author_refs(attrs["delegate_refs"]),
         :ok <- validate_statement_count(statements) do
      create_reconsideration(
        user,
        Map.drop(attrs, ["statement_refs", "delegate_refs"]),
        Enum.map(statements, & &1.id),
        Enum.map(delegates, & &1.id)
      )
    end
  end

  def create_reconsideration(%User{} = user, attrs, statement_ids, delegate_ids) do
    statement_ids =
      statement_ids |> Enum.map(&normalize_id/1) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    delegate_ids =
      delegate_ids |> Enum.map(&normalize_id/1) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    statements = records_in_order(Statement, statement_ids)
    delegates = records_in_order(Author, delegate_ids)

    with :ok <- authorize_group_link(user, attrs),
         :ok <- validate_statement_count(statements),
         true <- length(statements) == length(statement_ids),
         true <- length(delegates) == length(delegate_ids) do
      attrs =
        attrs
        |> Map.new()
        |> Map.put("creator_id", user.author_id)
        |> Map.put_new("published", true)
        |> Map.put("slug", unique_slug(attrs["title"] || attrs[:title]))

      Repo.transaction(fn ->
        reconsideration =
          %Reconsideration{}
          |> Reconsideration.changeset(attrs)
          |> insert_or_rollback()

        statements
        |> Enum.with_index()
        |> Enum.each(fn {statement, position} ->
          %ReconsiderationStatement{}
          |> ReconsiderationStatement.changeset(%{
            reconsideration_id: reconsideration.id,
            statement_id: statement.id,
            statement_title: statement.title,
            position: position
          })
          |> insert_or_rollback()
        end)

        delegates
        |> Enum.with_index()
        |> Enum.each(fn {author, position} ->
          %Delegate{}
          |> Delegate.changeset(%{
            reconsideration_id: reconsideration.id,
            author_id: author.id,
            position: position
          })
          |> insert_or_rollback()
        end)

        reconsideration = get_reconsideration!(reconsideration.id)
        enqueue_created_notification(reconsideration)
        reconsideration
      end)
      |> unwrap_transaction()
    else
      false -> {:error, "One or more statements or people could not be found."}
      {:error, _reason} = error -> error
    end
  end

  defp authorize_group_link(user, attrs) do
    group_id = Map.get(attrs, "group_id", Map.get(attrs, :group_id))

    if group_id in [nil, ""] or YouCongress.Accounts.admin?(user) do
      :ok
    else
      {:error, "Only admins can link a group."}
    end
  end

  defp enqueue_created_notification(%Reconsideration{creator: creator} = reconsideration) do
    ReconsiderationCreatedNotificationWorker.new(%{
      "creator_name" => creator.name || creator.username || "Not provided",
      "reconsideration_url" => Endpoint.url() <> "/@#{creator.username}/r/#{reconsideration.slug}"
    })
    |> Oban.insert!()
  end

  # Only an explicit account save may redeem the local receipt. The consent lock
  # protects the whole transfer, including an existing account's duplicate.
  def claim_anonymous(page, %User{} = user, receipt, responses) do
    YouCongress.Privacy.VotingConsent.with_consent(user, fn ->
      owner = Repo.get!(User, user.id)

      unless YouCongress.Accounts.adult_confirmed?(owner) and
               YouCongress.Accounts.sign_up_complete?(owner),
             do: Repo.rollback(:account_incomplete)

      original = Guest.take!(page.id, receipt)

      if participated?(page.id, owner.author_id) do
        {:ok, :kept_account}
      else
        do_submit_response(page, owner, responses || original, [], nil, [])
      end
    end)
    |> Updates.results_changed(page.id)
  end

  def submit_response(
        %Reconsideration{} = reconsideration,
        %User{} = user,
        responses,
        delegate_ids,
        council_list_id \\ nil
      ) do
    submit_response(reconsideration, user, responses, delegate_ids, council_list_id, [])
  end

  def submit_response(
        %Reconsideration{} = reconsideration,
        %User{} = user,
        responses,
        delegate_ids,
        council_list_id,
        new_people
      ) do
    YouCongress.Privacy.VotingConsent.with_consent(user, fn ->
      lock_results!(reconsideration.id, reconsideration.results_version)

      do_submit_response(
        reconsideration,
        user,
        responses,
        delegate_ids,
        council_list_id,
        new_people
      )
    end)
    |> Updates.results_changed(reconsideration.id)
  end

  defp do_submit_response(
         reconsideration,
         user,
         responses,
         delegate_ids,
         council_list_id,
         new_people
       ) do
    statement_ids = Enum.map(reconsideration.reconsideration_statements, & &1.statement_id)

    with {:ok, normalized_responses} <- normalize_responses(responses),
         :ok <- validate_response_statements(normalized_responses, statement_ids),
         {:ok, normalized_delegate_ids} <- normalize_delegate_ids(delegate_ids),
         :ok <- validate_delegates(normalized_delegate_ids),
         {:ok, normalized_new_people} <- normalize_new_people(new_people),
         :ok <- authorize_new_people(user, normalized_new_people),
         false <- participated?(reconsideration.id, user.author_id) do
      Repo.transaction(fn ->
        created_delegate_ids = resolve_new_people(normalized_new_people)

        normalized_delegate_ids =
          (normalized_delegate_ids ++ created_delegate_ids)
          |> Enum.uniq()
          |> Enum.reject(&(&1 == user.author_id))

        persist_response(
          reconsideration,
          user,
          normalized_responses,
          normalized_delegate_ids,
          council_list_id
        )
      end)
      |> unwrap_transaction()
    else
      true -> {:error, :already_submitted}
      {:error, _reason} = error -> error
    end
  end

  def remove_response(%Reconsideration{} = reconsideration, %User{} = user, response_id \\ nil) do
    Repo.transaction(fn ->
      # Publication, deletion, and consent withdrawal also lock this user row.
      user = Repo.one!(from u in User, where: u.id == ^user.id, lock: "FOR UPDATE")
      lock_results!(reconsideration.id, reconsideration.results_version)
      responses = responses_for_author(reconsideration.id, user.author_id)

      # A removal queued by an older view must never delete a replacement response.
      if responses == [] or (response_id && not Enum.any?(responses, &(&1.id == response_id))) do
        Repo.rollback(:not_submitted)
      end

      remove_saved_response(reconsideration, user, responses)
    end)
    |> unwrap_transaction()
    |> Updates.results_changed(reconsideration.id)
  end

  defp remove_saved_response(reconsideration, user, responses) do
    selections =
      from(selection in DelegateSelection,
        where:
          selection.reconsideration_id == ^reconsideration.id and
            selection.participant_author_id == ^user.author_id
      )

    Enum.each(responses, &remove_statement_response(&1, user))

    selections
    |> Repo.all()
    |> Enum.each(&remove_submitted_selection(user, &1))

    Repo.delete_all(
      from response in Response,
        where:
          response.reconsideration_id == ^reconsideration.id and
            response.author_id == ^user.author_id
    )

    Repo.delete_all(selections)
    :removed
  end

  defp persist_response(reconsideration, user, responses, delegate_ids, list_id) do
    saved_responses =
      Enum.map(responses, fn {statement_id, answers} ->
        persist_statement_response(reconsideration, user, statement_id, answers)
      end)

    {:ok, council} = Councils.ensure(user.author_id)
    selected_list_id = YouCongress.TrustRankings.parse_id(list_id)

    list =
      Enum.find(council.lists, fn l ->
        if selected_list_id, do: l.id == selected_list_id, else: l.fallback
      end)

    if is_nil(list), do: Repo.rollback(:invalid_list)
    original_ids = Enum.map(list.members, & &1.author_id)
    attrs = Councils.editable(council)

    lists =
      Enum.map(attrs.lists, fn l ->
        if l.id == list.id,
          do: %{
            l
            | members: l.members ++ Enum.map(delegate_ids -- original_ids, &%{author_id: &1})
          },
          else: l
      end)

    council =
      if delegate_ids == [] do
        council
      else
        case Councils.save(user, %{attrs | lists: lists}) do
          {:ok, saved} -> saved
          {:error, reason} -> Repo.rollback(reason)
        end
      end

    Enum.each(delegate_ids, fn delegate_id ->
      member =
        Repo.get_by(YouCongress.Councils.PeopleListMember,
          people_list_id: list.people_list_id,
          author_id: delegate_id
        )

      %DelegateSelection{}
      |> DelegateSelection.changeset(%{
        reconsideration_id: reconsideration.id,
        participant_author_id: user.author_id,
        delegate_author_id: delegate_id,
        council_list_id: list.id,
        council_member_id: member.id,
        council_version: council.version,
        created_membership: delegate_id not in original_ids
      })
      |> insert_or_rollback()
    end)

    YouCongress.TrustNetwork.notify(
      reconsideration.creator_id,
      "reconsider:#{reconsideration.id}:#{user.author_id}",
      "A reader responded to your Reconsider page.",
      "/reconsider/#{reconsideration.slug}"
    )

    saved_responses
  end

  defp persist_statement_response(reconsideration, user, statement_id, answers) do
    previous =
      Repo.one(
        from v in Votes.Vote,
          where: v.statement_id == ^statement_id and v.author_id == ^user.author_id,
          lock: "FOR UPDATE"
      )

    opinion = publish_comment(user, statement_id, answers.comment)
    vote = persist_response_vote(previous, user, statement_id, answers.after, opinion)

    prior =
      if vote && previous && previous.direct do
        previous
        |> Map.take([
          :answer,
          :direct,
          :twin,
          :opinion_id,
          :origin,
          :cast_by_user_id,
          :verification_status,
          :revision
        ])
        |> Jason.encode!()
        |> Jason.decode!()
      end

    %Response{}
    |> Response.changeset(%{
      reconsideration_id: reconsideration.id,
      statement_id: statement_id,
      author_id: user.author_id,
      before_answer: answers.before,
      after_answer: answers.after,
      published_opinion_id: opinion && opinion.id,
      cast_vote_id: vote && vote.id,
      cast_vote_updated_at: vote && vote.updated_at,
      cast_vote_revision: vote && vote.revision,
      previous_vote: prior
    })
    |> insert_or_rollback()
  end

  defp publish_comment(_user, _statement_id, nil), do: nil

  defp publish_comment(user, statement_id, content) do
    case PublicOpinions.create(user, statement_id, content) do
      {:ok, opinion} -> opinion
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp persist_response_vote(previous, user, statement_id, answer, opinion) do
    # Keep a private response separate from the author's existing public position.
    unless is_nil(opinion) && previous && previous.opinion_id do
      attrs = %{
        statement_id: statement_id,
        answer: answer,
        author_id: user.author_id,
        user_id: user.id,
        opinion_id: opinion && opinion.id,
        direct: true,
        twin: false
      }

      # Do not re-query and update a vote created after the privacy check.
      # An insert conflict rolls back instead of changing a new public vote.
      result =
        if previous,
          do: Votes.update_vote(previous, attrs),
          else: Votes.create_vote(attrs)

      case result do
        {:ok, saved_vote} -> saved_vote
        {:error, reason} -> Repo.rollback(reason)
      end
    end
  end

  defp remove_statement_response(response, user) do
    case Votes.restore_response_vote(response, user) do
      {:ok, vote} -> record_restored_vote(response.previous_vote, vote)
      {:error, reason} -> Repo.rollback(reason)
    end

    remove_published_opinion(response)
  end

  # A newer Reconsider can temporarily replace an earlier one's public vote.
  # Give the earlier response the new revision when that vote is restored.
  defp record_restored_vote(
         %{"opinion_id" => opinion_id, "revision" => revision},
         %Votes.Vote{opinion_id: opinion_id} = vote
       )
       when not is_nil(opinion_id) do
    from(r in Response,
      where:
        r.published_opinion_id == ^opinion_id and r.cast_vote_id == ^vote.id and
          r.cast_vote_revision == ^revision
    )
    |> Repo.update_all(
      set: [cast_vote_revision: vote.revision, cast_vote_updated_at: vote.updated_at]
    )
  end

  defp record_restored_vote(_previous_vote, _vote), do: :ok

  defp remove_published_opinion(%Response{published_opinion_id: nil}), do: :ok

  defp remove_published_opinion(response) do
    if opinion =
         Repo.get_by(Opinion, id: response.published_opinion_id, author_id: response.author_id) do
      # Skip this vote if a later Reconsider still has it in its undo history.
      from(r in Response,
        where:
          r.author_id == ^response.author_id and r.statement_id == ^response.statement_id and
            fragment("?->>'opinion_id' = ?", r.previous_vote, ^to_string(opinion.id))
      )
      |> Repo.update_all(set: [previous_vote: response.previous_vote])

      case Opinions.delete_opinion(opinion) do
        {:ok, _} -> :ok
        {:error, reason} -> Repo.rollback(reason)
      end
    end
  end

  @doc false
  def erase_private_participation(%User{} = user) do
    from(s in DelegateSelection, where: s.participant_author_id == ^user.author_id)
    |> Repo.all()
    |> Enum.each(&remove_submitted_selection(user, &1))

    {_, page_ids} =
      Repo.delete_all(
        from r in Response, where: r.author_id == ^user.author_id, select: r.reconsideration_id
      )

    Repo.delete_all(
      from s in DelegateSelection, where: s.participant_author_id == ^user.author_id
    )

    Enum.uniq(page_ids)
  end

  defp remove_submitted_selection(user, selection) do
    council = Councils.get(user.author_id)

    if selection.created_membership && council && council.version == selection.council_version do
      Repo.delete_all(
        from m in YouCongress.Councils.PeopleListMember,
          join: l in YouCongress.Councils.List,
          on: l.people_list_id == m.people_list_id,
          where: m.id == ^selection.council_member_id and l.id == ^selection.council_list_id
      )

      selected = Enum.find(council.lists, &(&1.id == selection.council_list_id))
      if selected, do: YouCongress.PeopleLists.refresh_dependents([selected.people_list_id])
    end
  end

  def submit_pending(%User{} = user, %{"slug" => slug} = payload) do
    reconsideration = get_reconsideration_by_slug!(slug)

    submit_response(
      reconsideration,
      user,
      payload["responses"] || %{},
      payload["delegate_ids"] || [],
      payload["council_list_id"],
      payload["new_people"] || []
    )
  rescue
    Ecto.NoResultsError -> {:error, :not_found}
  end

  def participated?(reconsideration_id, author_id) do
    Repo.exists?(
      from r in Response,
        where: r.reconsideration_id == ^reconsideration_id and r.author_id == ^author_id
    )
  end

  def responses_for_author(reconsideration_id, author_id) do
    Repo.all(
      from r in Response,
        where: r.reconsideration_id == ^reconsideration_id and r.author_id == ^author_id,
        order_by: r.statement_id
    )
  end

  @segments ~w(all anonymous email phone unverified)
  def segments, do: @segments

  # Group first so that changing two answers still counts as one person changing their mind.
  defp participants(base) do
    from r in base,
      left_join: u in User,
      on: u.author_id == r.author_id,
      group_by: r.author_id,
      select: %{
        author_id: r.author_id,
        segment:
          fragment(
            """
            CASE WHEN MAX(?) IS NOT NULL THEN 'phone'
                 WHEN MAX(?) IS NOT NULL THEN 'email'
                 ELSE 'unverified' END
            """,
            u.phone_number_confirmed_at,
            u.email_confirmed_at
          ),
        changed: fragment("bool_or(? <> ?)", r.before_answer, r.after_answer)
      }
  end

  # Read all segments and guest totals in a single database snapshot. A
  # concurrent signup transfer must appear on exactly one side of the tally.
  def result_stats(page) do
    base = from r in Response, where: r.reconsideration_id == ^page.id
    participants = participants(base)

    totals =
      from p in subquery(participants),
        group_by: p.segment,
        select: %{segment: p.segment, total: count(), changed: filter(count(), p.changed)}

    transitions =
      from r in base,
        join: p in subquery(participants),
        on: p.author_id == r.author_id,
        group_by: [p.segment, r.statement_id, r.before_answer, r.after_answer],
        select: %{
          segment: p.segment,
          statement_id: r.statement_id,
          before_answer: r.before_answer,
          after_answer: r.after_answer,
          count: count()
        }

    rows =
      Repo.all(
        from(page in Reconsideration,
          where: page.id == ^page.id,
          left_join: g in "reconsideration_guest_totals",
          on: g.reconsideration_id == page.id,
          left_join: t in subquery(totals),
          on: true,
          left_join: answer in subquery(transitions),
          on: answer.segment == t.segment,
          select: {g.counters, t, answer}
        ),
        log: false
      )

    # The outer joins also cover a questionnaire with only guest responses.
    guests = elem(hd(rows), 0) || %{}
    accounts = Enum.reject(rows, fn {_, t, _} -> is_nil(t.segment) end)
    counts = segment_totals(accounts, :total, guests["total"])
    changes = segment_totals(accounts, :changed, guests["changed"])
    answers = Enum.map(accounts, &elem(&1, 2))

    # Keep empty filters available as votes move between verification groups.
    Map.new(@segments, fn name ->
      total = Map.get(counts, name, 0)
      changed = Map.get(changes, name, 0)
      counters = if name in ["all", "anonymous"], do: guests, else: %{}

      by_statement =
        answers
        |> Enum.filter(&(name == "all" or &1.segment == name))
        |> Enum.map(&Map.delete(&1, :segment))
        |> Enum.group_by(& &1.statement_id)

      {name,
       %{
         segment: name,
         counts: counts,
         total_participants: total,
         changed_participants: changed,
         unchanged_participants: total - changed,
         changed_percent: percent(changed, total),
         statements: statement_stats(page, counters, by_statement)
       }}
    end)
  end

  defp segment_totals(rows, key, guests) do
    accounts = Map.new(rows, fn {_, t, _} -> {t.segment, t[key]} end)
    groups = if guests && guests > 0, do: Map.put(accounts, "anonymous", guests), else: accounts
    Map.put(groups, "all", Enum.sum(Map.values(groups)))
  end

  defp segment_query(base, _, "all"), do: base
  defp segment_query(base, _, "anonymous"), do: where(base, [r], is_nil(r.author_id))

  defp segment_query(base, participants, segment) do
    authors = from p in subquery(participants), where: p.segment == ^segment, select: p.author_id
    where(base, [r], r.author_id in subquery(authors))
  end

  def stats(%Reconsideration{} = reconsideration, segment \\ "all") when segment in @segments do
    base = from r in Response, where: r.reconsideration_id == ^reconsideration.id
    stats = result_stats(reconsideration)[segment]
    base = segment_query(base, participants(base), segment)

    delegate_counts =
      DelegateSelection
      |> where([selection], selection.reconsideration_id == ^reconsideration.id)
      |> where(
        [selection],
        selection.participant_author_id in subquery(select(base, [r], r.author_id))
      )
      |> group_by([selection], selection.delegate_author_id)
      |> select([selection], {selection.delegate_author_id, count(selection.id)})
      |> Repo.all()
      |> Map.new()

    delegates = delegate_stats(reconsideration, delegate_counts, stats.total_participants)
    Map.put(stats, :delegates, delegates)
  end

  defp statement_stats(reconsideration, guests, transitions_by_statement) do
    Enum.map(reconsideration.reconsideration_statements, fn item ->
      transitions =
        Guest.transitions(guests, item.statement_id) ++
          Map.get(transitions_by_statement, item.statement_id, [])

      total = Enum.sum_by(transitions, & &1.count)

      changed =
        transitions
        |> Enum.reject(&(&1.before_answer == &1.after_answer))
        |> Enum.sum_by(& &1.count)

      transitions =
        transitions
        |> Enum.group_by(&{&1.before_answer, &1.after_answer})
        |> Enum.map(fn {_, [row | _] = rows} ->
          n = Enum.sum_by(rows, & &1.count)
          Map.merge(row, %{count: n, percent: percent(n, total)})
        end)
        |> Enum.sort_by(&transition_sort_key/1)

      %{
        statement_id: item.statement_id,
        title: item.statement_title,
        total: total,
        changed: changed,
        unchanged: total - changed,
        changed_percent: percent(changed, total),
        transitions: transitions
      }
    end)
  end

  defp delegate_stats(reconsideration, delegate_counts, total_participants) do
    curated_ids = Enum.map(reconsideration.delegates, & &1.author_id)
    added_ids = Map.keys(delegate_counts) -- curated_ids
    all_ids = curated_ids ++ added_ids
    quote_counts = delegate_quote_counts_by_ids(all_ids)

    authors_by_id =
      Author
      |> where([author], author.id in ^all_ids)
      |> Repo.all()
      |> Map.new(fn author ->
        {author.id, %{author | quotes_count: Map.get(quote_counts, author.id, 0)}}
      end)

    curated_rows =
      Enum.map(reconsideration.delegates, fn delegate ->
        delegate_stat(
          Map.fetch!(authors_by_id, delegate.author_id),
          delegate_counts,
          total_participants
        )
      end)

    added_rows =
      added_ids
      |> Enum.map(&Map.fetch!(authors_by_id, &1))
      |> Enum.sort_by(fn author ->
        {-Map.get(delegate_counts, author.id, 0),
         String.downcase(author.name || author.twitter_username || "")}
      end)
      |> Enum.map(&delegate_stat(&1, delegate_counts, total_participants))

    curated_rows ++ added_rows
  end

  defp delegate_stat(author, counts, total_participants) do
    count = Map.get(counts, author.id, 0)

    %{
      author_id: author.id,
      author: author,
      count: count,
      percent: percent(count, total_participants)
    }
  end

  defp transition_sort_key(transition) do
    {-transition.count, answer_sort_order(transition.before_answer),
     answer_sort_order(transition.after_answer)}
  end

  defp answer_sort_order(:for), do: 0
  defp answer_sort_order(:abstain), do: 1
  defp answer_sort_order(:against), do: 2

  defp preload_experience(reconsideration) do
    statement_query =
      from rs in ReconsiderationStatement, order_by: rs.position, preload: [:statement]

    delegate_query = from d in Delegate, order_by: d.position, preload: [:author]

    reconsideration =
      Repo.preload(reconsideration,
        creator: [],
        group: [],
        reconsideration_statements: statement_query,
        delegates: delegate_query
      )

    quote_counts =
      delegate_quote_counts_by_ids(Enum.map(reconsideration.delegates, & &1.author_id))

    delegates =
      Enum.map(reconsideration.delegates, fn delegate ->
        author = %{
          delegate.author
          | quotes_count: Map.get(quote_counts, delegate.author_id, 0)
        }

        %{delegate | author: author}
      end)

    %{reconsideration | delegates: delegates}
  end

  defp delegate_quote_counts_by_ids([]), do: %{}

  defp delegate_quote_counts_by_ids(author_ids) do
    from(opinion in Opinion,
      where:
        opinion.author_id in ^author_ids and
          not (is_nil(opinion.source_url) and is_nil(opinion.source_text)) and
          opinion.twin == false,
      group_by: opinion.author_id,
      select: {opinion.author_id, count(opinion.id)}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp resolve_statement_refs(value) do
    resolve_refs(
      value,
      fn ref ->
        case ref_path(ref) do
          "/p/" <> slug ->
            Repo.get_by(Statement, slug: slug)

          id_or_slug ->
            maybe_get(Statement, normalize_id(id_or_slug)) ||
              Repo.get_by(Statement, slug: id_or_slug)
        end
      end,
      "statement"
    )
  end

  defp resolve_author_refs(value) do
    resolve_refs(
      value,
      fn ref ->
        case ref_path(ref) do
          "/x/" <> username -> Repo.get_by(Author, twitter_username: username)
          "/a/" <> id -> maybe_get(Author, normalize_id(id))
          "@" <> username -> Repo.get_by(Author, twitter_username: username)
          id -> maybe_get(Author, normalize_id(id))
        end
      end,
      "person"
    )
  end

  defp resolve_refs(value, resolver, label) do
    refs = split_refs(value)

    refs
    |> Enum.reduce_while({:ok, []}, fn ref, {:ok, records} ->
      case resolver.(ref) do
        nil -> {:halt, {:error, "Could not find #{label} “#{ref}”."}}
        record -> {:cont, {:ok, [record | records]}}
      end
    end)
    |> case do
      {:ok, records} -> {:ok, records |> Enum.reverse() |> Enum.uniq_by(& &1.id)}
      error -> error
    end
  end

  defp split_refs(value) when is_binary(value) do
    value
    |> String.split(~r/[\n,]+/)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
  end

  defp split_refs(_), do: []

  defp ref_path(ref) do
    case URI.parse(ref) do
      %URI{scheme: scheme, path: path} when scheme in ["http", "https"] and is_binary(path) ->
        path

      _ ->
        ref
    end
  end

  defp records_in_order(_schema, []), do: []

  defp records_in_order(schema, ids) do
    records = schema |> where([record], record.id in ^ids) |> Repo.all() |> Map.new(&{&1.id, &1})
    Enum.map(ids, &Map.get(records, &1)) |> Enum.reject(&is_nil/1)
  end

  defp validate_statement_count(statements) when length(statements) in 1..3, do: :ok
  defp validate_statement_count(_), do: {:error, "Choose between one and three statements."}

  defp normalize_responses(responses) when is_map(responses) do
    responses
    |> Enum.reduce_while({:ok, []}, fn {statement_id, answers}, {:ok, acc} ->
      with id when is_integer(id) <- normalize_id(statement_id),
           {:ok, answers} <- normalize_statement_response(answers) do
        {:cont, {:ok, [{id, answers} | acc]}}
      else
        _ -> {:halt, {:error, :invalid_answers}}
      end
    end)
    |> case do
      {:ok, normalized} -> {:ok, Enum.reverse(normalized)}
      error -> error
    end
  end

  defp normalize_responses(_), do: {:error, :invalid_answers}

  defp normalize_statement_response(answers) when is_map(answers) do
    with {:ok, before_answer} <- normalize_answer(answers["before"] || answers[:before]),
         {:ok, after_answer} <- normalize_answer(answers["after"] || answers[:after]),
         {:ok, comment} <- normalize_comment(answers["comment"] || answers[:comment]) do
      {:ok, %{before: before_answer, after: after_answer, comment: comment}}
    end
  end

  defp normalize_statement_response(_), do: {:error, :invalid_answers}

  defp normalize_comment(nil), do: {:ok, nil}

  defp normalize_comment(comment) when is_binary(comment) do
    case String.trim(comment) do
      "" -> {:ok, nil}
      trimmed -> {:ok, trimmed}
    end
  end

  defp normalize_comment(_), do: {:error, :invalid_answers}

  defp validate_response_statements(responses, statement_ids) do
    response_ids = responses |> MapSet.new(&elem(&1, 0))

    if length(responses) == length(statement_ids) and response_ids == MapSet.new(statement_ids),
      do: :ok,
      else: {:error, :incomplete_answers}
  end

  defp normalize_delegate_ids(delegate_ids) when is_list(delegate_ids) do
    ids = delegate_ids |> Enum.map(&normalize_id/1)

    if Enum.all?(ids, &is_integer/1),
      do: {:ok, Enum.uniq(ids)},
      else: {:error, :invalid_delegates}
  end

  defp normalize_delegate_ids(nil), do: {:ok, []}
  defp normalize_delegate_ids(_), do: {:error, :invalid_delegates}

  defp validate_delegates([]), do: :ok

  defp validate_delegates(ids) do
    if Repo.aggregate(from(author in Author, where: author.id in ^ids), :count) == length(ids),
      do: :ok,
      else: {:error, :invalid_delegates}
  end

  defp normalize_new_people(nil), do: {:ok, []}

  defp normalize_new_people(people) when is_list(people) do
    people
    |> Enum.reduce_while({:ok, []}, fn person, {:ok, acc} ->
      case normalize_new_person(person) do
        {:ok, normalized} -> {:cont, {:ok, [normalized | acc]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, normalized} -> {:ok, Enum.reverse(normalized)}
      error -> error
    end
  end

  defp normalize_new_people(_), do: {:error, {:invalid_person, "Invalid person data."}}

  defp normalize_new_person(person) when is_map(person) do
    name = present_value(person["name"] || person[:name])
    bio = present_value(person["bio"] || person[:bio])
    wikipedia_url = present_value(person["wikipedia_url"] || person[:wikipedia_url])

    raw_x =
      present_value(
        person["x"] || person[:x] || person["twitter_username"] || person[:twitter_username]
      )

    with {:ok, twitter_username} <- normalize_x_username(raw_x),
         {:ok, wikipedia_url, wikipedia_title} <- normalize_wikipedia_url(wikipedia_url),
         :ok <- validate_person_route(twitter_username, wikipedia_url, name, bio) do
      {:ok,
       %{
         name: name || wikipedia_title,
         bio: bio,
         wikipedia_url: wikipedia_url,
         twitter_username: twitter_username,
         twin_origin: false
       }}
    end
  end

  defp normalize_new_person(_), do: {:error, {:invalid_person, "Invalid person data."}}

  defp present_value(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      value -> value
    end
  end

  defp present_value(_), do: nil

  defp normalize_x_username(nil), do: {:ok, nil}

  defp normalize_x_username(value) do
    username =
      value
      |> String.trim()
      |> String.replace(~r{\Ahttps?://(?:www\.)?(?:x\.com|twitter\.com)/}i, "")
      |> String.trim_leading("@")
      |> String.trim_trailing("/")

    if Regex.match?(~r/\A[A-Za-z0-9_]{1,15}\z/, username) do
      {:ok, username}
    else
      {:error, {:invalid_person, "Enter a valid X handle or profile URL."}}
    end
  end

  defp normalize_wikipedia_url(nil), do: {:ok, nil, nil}

  defp normalize_wikipedia_url(value) do
    case WikipediaUrl.parse(value) do
      {:ok, %{title: title}} ->
        {:ok, value, title |> String.replace("_", " ") |> String.trim()}

      {:error, :invalid_url} ->
        {:error, {:invalid_person, "Enter a valid HTTPS Wikipedia article URL."}}
    end
  end

  defp validate_person_route(x, wikipedia_url, _name, _bio)
       when not is_nil(x) or not is_nil(wikipedia_url),
       do: :ok

  defp validate_person_route(nil, nil, name, bio) when not is_nil(name) and not is_nil(bio),
    do: :ok

  defp validate_person_route(_, _, _, _) do
    {:error,
     {:invalid_person, "Provide an X profile, a Wikipedia article, or both name and bio."}}
  end

  defp authorize_new_people(_user, []), do: :ok

  defp authorize_new_people(user, _people) do
    if Permissions.blocked?(user),
      do: {:error, :forbidden},
      else: :ok
  end

  defp resolve_new_people(people) do
    Enum.map(people, fn person ->
      lock_person_identities(person)

      x_author =
        person.twitter_username &&
          Authors.find_by(:twitter_username, person.twitter_username)

      wikipedia_author =
        person.wikipedia_url && Authors.find_by(:wikipedia_url, person.wikipedia_url)

      case {x_author, wikipedia_author} do
        {%Author{id: x_id}, %Author{id: wikipedia_id}} when x_id != wikipedia_id ->
          Repo.rollback(
            {:invalid_person, "That X profile and Wikipedia article belong to different people."}
          )

        {%Author{} = author, _} ->
          author.id

        {_, %Author{} = author} ->
          author.id

        {nil, nil} ->
          case Authors.create_author(person) do
            {:ok, author} -> author.id
            {:error, %Ecto.Changeset{} = changeset} -> Repo.rollback(changeset)
          end
      end
    end)
  end

  defp lock_person_identities(person) do
    [
      person.twitter_username && "x:" <> String.downcase(person.twitter_username),
      person.wikipedia_url && "wikipedia:" <> String.downcase(person.wikipedia_url)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.sort()
    |> Enum.each(fn identity ->
      Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1))", [identity])
    end)
  end

  defp normalize_answer(answer) when answer in @answers, do: {:ok, answer}

  defp normalize_answer(answer) when is_binary(answer) do
    case answer do
      "for" -> {:ok, :for}
      "against" -> {:ok, :against}
      "abstain" -> {:ok, :abstain}
      _ -> {:error, :invalid_answer}
    end
  end

  defp normalize_answer(_), do: {:error, :invalid_answer}

  defp normalize_id(id) when is_integer(id), do: id

  defp normalize_id(id) when is_binary(id) do
    case Integer.parse(id) do
      {parsed, ""} -> parsed
      _ -> nil
    end
  end

  defp normalize_id(_), do: nil

  defp maybe_get(_schema, nil), do: nil
  defp maybe_get(schema, id), do: Repo.get(schema, id)

  defp insert_or_rollback(changeset) do
    case Repo.insert(changeset) do
      {:ok, record} -> record
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp unwrap_transaction({:ok, result}), do: {:ok, result}
  defp unwrap_transaction({:error, reason}), do: {:error, reason}

  defp unique_slug(title) do
    base =
      title
      |> to_string()
      |> Slug.slugify()
      |> to_string()
      |> String.slice(0, 70)
      |> String.trim_trailing("-")

    base = if base == "", do: "reconsider", else: base
    find_unique_slug(base, 1)
  end

  defp find_unique_slug(base, 1) do
    if Repo.exists?(from r in Reconsideration, where: r.slug == ^base),
      do: find_unique_slug(base, 2),
      else: base
  end

  defp find_unique_slug(base, suffix) do
    candidate = "#{base}-#{suffix}"

    if Repo.exists?(from r in Reconsideration, where: r.slug == ^candidate),
      do: find_unique_slug(base, suffix + 1),
      else: candidate
  end

  defp percent(_part, 0), do: 0
  defp percent(part, total), do: round(part * 100 / total)
end
