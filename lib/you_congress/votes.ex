defmodule YouCongress.Votes do
  @moduledoc """
  The Votes context.
  """

  import Ecto.Query, warn: false

  alias YouCongress.Countries
  alias YouCongress.Accounts.Permissions
  alias YouCongress.Accounts.User
  alias YouCongress.DelegationVotes
  alias YouCongress.Endorsements
  alias YouCongress.Authors.Author
  alias YouCongress.Opinions
  alias YouCongress.Opinions.Opinion
  alias YouCongress.OpinionsStatements.OpinionStatement
  alias YouCongress.Votes.Vote
  alias YouCongress.Repo
  alias YouCongress.Workers.SyncStatementOpinionsCountWorker

  @doc """
  Returns the list of votes.

  ## Examples

      iex> list_votes()
      [%Vote{}, ...]

  """
  def list_votes do
    Repo.all(Vote.current())
  end

  def list_votes(opts) when is_list(opts) do
    preload_tables = Keyword.get(opts, :preload, [])

    base_query =
      from(v in Vote.current(),
        join: a in assoc(v, :author),
        left_join: o in assoc(v, :opinion),
        select: v
      )

    Enum.reduce(
      opts,
      base_query,
      fn
        {:author_ids, author_ids}, query ->
          where(query, [v], v.author_id in ^author_ids)

        {:statement_ids, statement_ids}, query ->
          where(query, [v], v.statement_id in ^statement_ids)

        {:opinion_ids, opinion_ids}, query ->
          where(query, [v], v.opinion_id in ^opinion_ids)

        {:twin, twin}, query ->
          where(query, [v], v.twin == ^twin)

        {:direct, direct}, query ->
          where(query, [v], v.direct == ^direct)

        {:without_opinion, without_opinion}, query ->
          where(query, [v], is_nil(v.opinion_id) == ^without_opinion)

        {:order_by, order_by}, query ->
          order_by(query, ^order_by)

        {:order_by_strong_opinions_first, true}, query ->
          from [v, _a, o] in query,
            order_by: [
              desc:
                fragment(
                  "CASE
                  WHEN ? = true THEN 1
                  ELSE 0
                  END",
                  v.direct
                ),
              desc:
                fragment(
                  "CASE
                  WHEN ? IS NULL THEN 0
                  ELSE 1
                  END",
                  v.opinion_id
                ),
              desc:
                fragment(
                  "CASE
                  WHEN ? IS NULL THEN 0
                  ELSE 1
                  END",
                  coalesce(o.source_url, o.source_text)
                ),
              desc: o.likes_count,
              desc: o.descendants_count,
              desc: v.answer
            ]

        {:order_by_recent_opinions_first, true}, query ->
          from [_v, _a, o] in query,
            order_by: [desc_nulls_last: o.date, desc: o.id]

        {:limit, limit}, query ->
          limit(query, ^limit)

        {:offset, offset}, query ->
          offset(query, ^offset)

        _, query ->
          query
      end
    )
    |> preload(^preload_tables)
    |> Repo.all()
  end

  @doc """
  Returns the list of votes for a statement.

  ## Examples

        iex> list_votes("Nuclear Energy")
        [%Vote{}, ...]

  """
  @spec list_votes(integer, Keyword.t() | nil) :: [Vote.t(), ...]
  def list_votes(statement_id, opts \\ []) do
    include_tables = Keyword.get(opts, :include, [])

    Vote.current()
    |> where([v], v.statement_id == ^statement_id)
    |> preload(^include_tables)
    |> Repo.all()
  end

  @doc """
  Returns the list of votes for a statement with opinion.
  """
  @spec list_votes_with_opinion(integer, Keyword.t()) :: [Vote.t(), ...]
  def list_votes_with_opinion(statement_id, opts \\ []) do
    include_tables = Keyword.get(opts, :include, [])
    exclude_ids = Keyword.get(opts, :exclude_ids, [])
    twin_options = Keyword.get(opts, :twin_options, [true, false])
    source_filter = Keyword.get(opts, :source_filter)
    answer = Keyword.get(opts, :answer)
    author_country = Keyword.get(opts, :author_country)
    opinion_order = Keyword.get(opts, :opinion_order, :new)
    limit_opt = Keyword.get(opts, :limit)
    offset_opt = Keyword.get(opts, :offset)

    statement_id
    |> votes_with_opinion_query(exclude_ids, twin_options)
    |> filter_by_source(source_filter)
    |> filter_by_answer(answer)
    |> filter_by_author_country(author_country)
    |> order_votes_with_opinion(opinion_order)
    |> maybe_limit(limit_opt)
    |> maybe_offset(offset_opt)
    |> preload(^include_tables)
    |> Repo.all()
    |> with_alternate_sourced_opinions(statement_id)
  end

  defp order_votes_with_opinion(query, :top) do
    current_year = Date.utc_today().year
    current_year_start = Date.new!(current_year, 1, 1)
    next_year_start = Date.new!(current_year + 1, 1, 1)

    order_by(query, [v, a, o, _os], [
      {:desc,
       fragment(
         "CASE WHEN NULLIF(BTRIM(?), '') IS NOT NULL THEN 1 ELSE 0 END",
         a.wikipedia_url
       )},
      {:desc,
       fragment(
         "CASE WHEN ? >= ? AND ? < ? THEN 1 ELSE 0 END",
         o.date,
         ^current_year_start,
         o.date,
         ^next_year_start
       )},
      {:desc_nulls_last, a.followers_count},
      # Stable tiebreakers keep paginated reads from repeating or skipping votes.
      {:desc, o.id},
      {:desc, v.id}
    ])
  end

  defp order_votes_with_opinion(query, _opinion_order) do
    order_by(query, [v, a, o, os], [
      {:desc,
       fragment(
         "CASE
            WHEN ? IN ('verified', 'ai_verified', 'endorsed')
             AND ? IN ('verified', 'ai_verified', 'endorsed')
             AND ? IN ('verified', 'ai_verified', 'endorsed') THEN 2
            WHEN ? IN ('verified', 'ai_verified', 'endorsed') THEN 1
            ELSE 0
          END",
         o.verification_status,
         os.verification_status,
         v.verification_status,
         o.verification_status
       )},
      fragment("? DESC NULLS LAST", o.date),
      {:desc, o.likes_count},
      fragment("? DESC", o.descendants_count),
      fragment("CASE
            WHEN ? IS NOT NULL THEN 1
            WHEN ? IS NOT NULL THEN 2
            WHEN ? = FALSE THEN 3
            ELSE 4
          END", coalesce(o.source_url, o.source_text), a.wikipedia_url, o.twin),
      {:desc, o.id},
      # Final tiebreaker so paginated reads never repeat or skip a vote.
      {:desc, v.id}
    ])
  end

  defp votes_with_opinion_query(statement_id, exclude_ids, twin_options) do
    Vote.current()
    |> join(:inner, [v], a in YouCongress.Authors.Author, on: v.author_id == a.id)
    |> join(:inner, [v, a], o in YouCongress.Opinions.Opinion, on: v.opinion_id == o.id)
    |> join(:left, [v, a, o], os in OpinionStatement,
      on: os.opinion_id == o.id and os.statement_id == v.statement_id
    )
    |> where(
      [v, a, o, os],
      v.statement_id == ^statement_id and not is_nil(v.opinion_id) and
        v.id not in ^exclude_ids and v.twin in ^twin_options
    )
  end

  defp filter_by_source(query, :quotes),
    do: where(query, [v, a, o, os], not (is_nil(o.source_url) and is_nil(o.source_text)))

  defp filter_by_source(query, :users),
    do: where(query, [v, a, o, os], is_nil(o.source_url) and is_nil(o.source_text))

  defp filter_by_source(query, _source_filter), do: query

  defp filter_by_answer(query, nil), do: query
  defp filter_by_answer(query, answer), do: where(query, [v, a, o, os], v.answer == ^answer)

  defp filter_by_author_country(query, nil), do: query

  defp filter_by_author_country(query, :unknown),
    do: where(query, [v, a, o, os], is_nil(a.country_id))

  defp filter_by_author_country(query, :eu),
    do: where(query, [v, a, o, os], a.country_id in ^Countries.eu_member_ids())

  defp filter_by_author_country(query, country_id),
    do: where(query, [v, a, o, os], a.country_id == ^country_id)

  defp maybe_limit(query, nil), do: query
  defp maybe_limit(query, limit), do: limit(query, ^limit)

  defp maybe_offset(query, nil), do: query
  defp maybe_offset(query, offset), do: offset(query, ^offset)

  def with_alternate_sourced_opinions([]), do: []

  def with_alternate_sourced_opinions(votes) when is_list(votes) do
    sourced_votes = Enum.filter(votes, &sourced_opinion_vote?/1)

    statement_ids =
      sourced_votes
      |> Enum.map(& &1.statement_id)
      |> Enum.uniq()

    author_ids =
      sourced_votes
      |> Enum.map(& &1.author_id)
      |> Enum.uniq()

    opinions_by_statement_author =
      Opinions.list_sourced_statement_opinions_by_statement_and_author(statement_ids, author_ids)

    Enum.map(votes, fn vote ->
      if sourced_opinion_vote?(vote) do
        alternate_opinions =
          vote
          |> ordered_alternate_opinions(
            Map.get(opinions_by_statement_author, {vote.statement_id, vote.author_id}, [])
          )

        Map.put(vote, :alternate_opinions, alternate_opinions)
      else
        vote
      end
    end)
  end

  defp with_alternate_sourced_opinions([], _statement_id), do: []

  defp with_alternate_sourced_opinions(votes, statement_id) do
    author_ids =
      votes
      |> Enum.filter(&sourced_opinion_vote?/1)
      |> Enum.map(& &1.author_id)
      |> Enum.uniq()

    opinions_by_author =
      Opinions.list_sourced_statement_opinions_by_author(statement_id, author_ids)

    Enum.map(votes, fn vote ->
      if sourced_opinion_vote?(vote) do
        alternate_opinions =
          vote
          |> ordered_alternate_opinions(Map.get(opinions_by_author, vote.author_id, []))

        Map.put(vote, :alternate_opinions, alternate_opinions)
      else
        vote
      end
    end)
  end

  defp sourced_opinion_vote?(%Vote{opinion: %{source_url: source_url, source_text: source_text}})
       when not (is_nil(source_url) and is_nil(source_text)),
       do: true

  defp sourced_opinion_vote?(_vote), do: false

  defp ordered_alternate_opinions(%Vote{opinion: current_opinion}, opinions) do
    if Enum.any?(opinions, &(&1.id == current_opinion.id)) do
      opinions
    else
      [current_opinion | opinions]
    end
  end

  @doc """
  Returns the list of votes for a statement without opinion.
  """
  @spec list_votes_without_opinion(integer, Keyword.t()) :: [Vote.t(), ...]
  def list_votes_without_opinion(statement_id, opts \\ []) do
    include_tables = Keyword.get(opts, :include, [])
    exclude_ids = Keyword.get(opts, :exclude_ids, [])
    twin_options = Keyword.get(opts, :twin_options, [true, false])
    answer_filter = Keyword.get(opts, :answer_filter)
    author_country = Keyword.get(opts, :author_country)

    base_query =
      Vote.current()
      |> join(:inner, [v], a in YouCongress.Authors.Author, on: v.author_id == a.id)
      |> where(
        [v, a],
        v.statement_id == ^statement_id and is_nil(v.opinion_id) and v.id not in ^exclude_ids and
          v.twin in ^twin_options
      )

    query =
      if answer_filter do
        base_query
        |> where([v, a], v.answer == ^answer_filter)
      else
        base_query
      end

    query =
      case author_country do
        nil -> query
        :unknown -> where(query, [v, a], is_nil(a.country_id))
        :eu -> where(query, [v, a], a.country_id in ^Countries.eu_member_ids())
        country_id -> where(query, [v, a], a.country_id == ^country_id)
      end

    query
    |> preload(^include_tables)
    |> Repo.all()
  end

  def list_votes_by_author_id(author_id, opts \\ []) do
    tables = Keyword.get(opts, :preload, [])

    Vote.current()
    |> where([v], v.author_id == ^author_id)
    |> preload(^tables)
    |> order_by(
      [v],
      fragment(
        "CASE
      WHEN ? IS NOT NULL AND ? = FALSE THEN 0
      WHEN ? IS NOT NULL AND ? = FALSE THEN 1
      WHEN ? = TRUE THEN 2
      ELSE 3
    END",
        # Conditions for the first WHEN (votes with non-AI opinion)
        v.opinion_id,
        v.twin,
        # Conditions for the second WHEN (votes with AI opinion)
        v.opinion_id,
        v.twin,
        # Conditions for the third WHEN (direct votes without opinion)
        v.direct
        # Else (delegated votes without opinion)
      )
    )
    |> Repo.all()
  end

  @doc """
  Returns a map of author_id => votes with each author's most recent votes,
  ordered by the date of the vote's opinion (descending). Votes without a
  dated opinion come last. AI twin votes are excluded.

  Options:
  - :limit - max votes per author (default 5)
  """
  def list_recent_votes_by_author_ids(author_ids, opts \\ [])

  def list_recent_votes_by_author_ids([], _opts), do: %{}

  def list_recent_votes_by_author_ids(author_ids, opts)
      when is_list(author_ids) and is_list(opts) do
    limit = Keyword.get(opts, :limit, 5)

    ranking_query =
      from(v in Vote.current(),
        left_join: o in assoc(v, :opinion),
        where: v.author_id in ^author_ids and v.twin == false,
        select: %{
          vote_id: v.id,
          author_id: v.author_id,
          rank:
            fragment(
              "ROW_NUMBER() OVER (PARTITION BY ? ORDER BY ? DESC NULLS LAST, ? DESC NULLS LAST, ? DESC)",
              v.author_id,
              o.date,
              o.id,
              v.id
            )
        }
      )

    from(v in Vote.current(),
      join: rv in subquery(ranking_query),
      on: rv.vote_id == v.id,
      where: rv.rank <= ^limit,
      order_by: [asc: rv.author_id, asc: rv.rank],
      preload: [:statement, :opinion]
    )
    |> Repo.all()
    |> Enum.group_by(& &1.author_id)
  end

  @doc """
  Gets a single vote.

  Raises `Ecto.NoResultsError` if the Vote does not exist.

  ## Examples

      iex> get_vote!(123)
      %Vote{}

      iex> get_vote!(456)
      ** (Ecto.NoResultsError)

  """
  def get_vote!(id), do: Repo.get!(Vote.current(), id)

  def get_vote(id) do
    Repo.get(Vote.current(), id)
  end

  def get_vote(id, preload: preload) do
    Vote.current()
    |> Repo.get(id)
    |> Repo.preload(preload)
  end

  @doc """
  Gets a single vote by some options.

  ## Examples

      iex> get_by(%{id: 123})
      %Vote{}

      iex> get_by(%{id: 456})
      nil
  """
  @spec get_by(map) :: Vote.t() | nil
  def get_by(options) do
    Repo.get_by(Vote.current(), options)
  end

  @doc """
  Gets a single vote by some options and preload some tables.
  """
  @spec get_by(Keyword.t(), Keyword.t()) :: Vote.t() | nil
  def get_by(options, preload: tables) do
    Vote.current()
    |> Repo.get_by(options)
    |> Repo.preload(tables)
  end

  @doc """
  Creates a vote.

  ## Examples

      iex> create_vote(%{field: value})
      {:ok, %Vote{}}

      iex> create_vote(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_vote(attrs \\ %{}) do
    YouCongress.Privacy.VotingConsent.with_private_vote_consent(attrs, nil, fn ->
      do_create_vote(attrs)
    end)
  end

  defp do_create_vote(attrs) do
    user_id = endorsement_user_id(attrs)
    attrs = provenance_attrs(attrs)

    %Vote{}
    |> Vote.changeset(attrs)
    |> Repo.insert()
    |> maybe_endorse_vote(user_id)
    |> maybe_refresh_vote_side_effects_after_create()
  end

  @doc """
  Creates a vote on behalf of an authenticated actor after enforcing permission
  to edit the target author's canonical vote.
  """
  def create_vote(%User{} = actor, attrs) do
    author_id = attrs[:author_id] || attrs["author_id"]

    if Permissions.can_edit_vote?(%{author_id: author_id}, actor) do
      attrs
      |> actor_attrs(actor)
      |> create_vote()
    else
      {:error, :forbidden}
    end
  end

  def create_vote(_actor, _attrs), do: {:error, :forbidden}

  @doc """
  Updates a vote.

  ## Examples

      iex> update_vote(vote, %{field: new_value})
      {:ok, %Vote{}}

      iex> update_vote(vote, %{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def update_vote(%Vote{} = vote, attrs) do
    YouCongress.Privacy.VotingConsent.with_private_vote_consent(attrs, vote, fn ->
      do_update_vote(vote, attrs)
    end)
  end

  defp do_update_vote(vote, attrs) do
    user_id = endorsement_user_id(attrs)

    Repo.transaction(fn ->
      current = Repo.one!(from v in Vote, where: v.id == ^vote.id, lock: "FOR UPDATE")
      attrs = provenance_attrs(attrs, current)

      current
      |> Vote.changeset(attrs)
      |> Ecto.Changeset.put_change(:revision, current.revision + 1)
      |> Repo.update()
      |> maybe_endorse_vote(user_id)
      |> maybe_refresh_vote_side_effects_after_update(current)
    end)
    |> case do
      {:ok, result} -> result
      {:error, reason} -> {:error, reason}
    end
  end

  @doc false
  def restore_response_vote(response, %User{} = user) do
    Repo.transaction(fn ->
      vote =
        Repo.one(
          from v in Vote,
            where: v.author_id == ^user.author_id and v.statement_id == ^response.statement_id,
            lock: "FOR UPDATE"
        )

      case revert_response_vote(vote, response, user) do
        {:ok, vote} -> vote
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  defp revert_response_vote(nil, _response, _user), do: {:ok, nil}

  defp revert_response_vote(vote, response, user) do
    cond do
      vote.id == response.cast_vote_id && vote.revision == response.cast_vote_revision ->
        restore_saved_response_vote(vote, response.previous_vote, user)

      response.published_opinion_id && vote.opinion_id == response.published_opinion_id ->
        # A later vote edit can still point at the opinion about to be deleted.
        if YouCongress.Privacy.VotingConsent.accepted?(user),
          do: update_vote(vote, %{opinion_id: nil}),
          else: delete_response_vote(vote)

      true ->
        {:ok, nil}
    end
  end

  defp restore_saved_response_vote(vote, nil, _user), do: delete_response_vote(vote)

  defp restore_saved_response_vote(vote, saved, user) do
    if restorable_response_vote?(saved["opinion_id"], user),
      do: apply_saved_response_vote(vote, saved),
      else: delete_response_vote(vote)
  end

  defp restorable_response_vote?(nil, user), do: YouCongress.Privacy.VotingConsent.accepted?(user)

  defp restorable_response_vote?(opinion_id, user) do
    Repo.exists?(from o in Opinion, where: o.id == ^opinion_id and o.author_id == ^user.author_id)
  end

  defp apply_saved_response_vote(vote, saved) do
    # Only the server's saved pre-response record reaches this path. Restoring
    # provenance must not turn previously inferred evidence into a self-cast vote.
    vote
    |> Vote.changeset(saved)
    |> Ecto.Changeset.put_change(:revision, vote.revision + 1)
    |> Repo.update()
    |> maybe_refresh_vote_side_effects_after_update(vote)
  end

  defp delete_response_vote(vote) do
    with {:ok, _} <- delete_vote(vote), do: {:ok, nil}
  end

  @doc """
  Updates a canonical vote on behalf of an authenticated actor after enforcing
  permission for the vote's author.
  """
  def update_vote(%User{} = actor, %Vote{} = vote, attrs) do
    if Permissions.can_edit_vote?(vote, actor) do
      attrs =
        attrs
        |> Map.drop([:author_id, "author_id"])
        |> Map.put(:author_id, vote.author_id)
        |> actor_attrs(actor)

      update_vote(vote, attrs)
    else
      {:error, :forbidden}
    end
  end

  def update_vote(_actor, _vote, _attrs), do: {:error, :forbidden}

  defp actor_attrs(attrs, actor) do
    attrs
    |> Map.drop([:user_id, "user_id"])
    |> Map.put(:user_id, actor.id)
  end

  @doc """
  Updates the author_id for all votes associated with a given opinion.

  This is used when an opinion's author is changed, to ensure votes
  remain associated with the correct author.

  ## Examples

      iex> update_author_for_opinion_votes(123, 456)
      {2, nil}

  """
  def update_author_for_opinion_votes(opinion_id, new_author_id) do
    query =
      from v in Vote,
        where: v.opinion_id == ^opinion_id

    Repo.update_all(query, set: [author_id: new_author_id])
  end

  @doc """
  Creates, updates or deletes a vote.
  """
  @spec create_or_update(map) :: {:ok, Vote.t()} | {:ok, :deleted} | {:error, String.t()}
  def create_or_update(%{statement_id: statement_id, author_id: author_id} = attrs) do
    case Repo.get_by(Vote, %{statement_id: statement_id, author_id: author_id}) do
      nil -> create_vote(attrs)
      vote -> update_vote(vote, attrs)
    end
  end

  @doc """
  Deletes a vote.

  ## Examples

      iex> delete_vote(vote)
      {:ok, %Vote{}}

      iex> delete_vote(vote)
      {:error, %Ecto.Changeset{}}

  """
  def delete_vote(%Vote{} = vote) do
    result = Repo.delete(vote)

    case result do
      {:ok, deleted_vote} ->
        refresh_vote_side_effects_after_delete(vote)
        {:ok, deleted_vote}

      error ->
        error
    end
  end

  def delete_vote(%{statement_id: statement_id, author_id: author_id}) do
    vote = Repo.get_by(Vote, statement_id: statement_id, author_id: author_id)

    result =
      from(v in Vote,
        where: v.statement_id == ^statement_id and v.author_id == ^author_id
      )
      |> Repo.delete_all()

    case {result, vote} do
      {{count, nil}, %Vote{} = existing_vote} when count > 0 ->
        refresh_vote_side_effects_after_delete(existing_vote)
        result

      _ ->
        result
    end
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking vote changes.

  ## Examples

      iex> change_vote(vote)
      %Ecto.Changeset{data: %Vote{}}

  """
  def change_vote(%Vote{} = vote, attrs \\ %{}) do
    Vote.changeset(vote, attrs)
  end

  @doc """
  Returns the number of votes.
  """
  @spec count() :: integer()
  def count do
    Repo.aggregate(Vote.current(), :count, :id)
  end

  def count_by_statement(statement_id) do
    from(v in Vote.current(),
      where: v.statement_id == ^statement_id,
      select: count(v.id)
    )
    |> Repo.one()
  end

  @doc """
  Returns the number of votes of an author.
  """
  @spec count_by_author_id(integer | nil) :: integer() | nil
  def count_by_author_id(nil), do: nil

  def count_by_author_id(author_id) do
    from(v in Vote.current(),
      where: v.author_id == ^author_id,
      select: count(v.id)
    )
    |> Repo.one()
  end

  @doc """
  Returns the number of votes of a statement.

  Example:
  > count_by_response(1)
  [{"for", 4}, {"against", 2}, {"abstain", 6}]
  """
  def count_by_response(statement_id, opts \\ []) do
    has_opinion_id = Keyword.get(opts, :has_opinion_id, nil)
    twin = Keyword.get(opts, :twin)
    author_country = Keyword.get(opts, :author_country)

    query =
      from(v in Vote.current(),
        where: v.statement_id == ^statement_id,
        group_by: v.answer,
        select: {v.answer, count(v.answer)}
      )

    query =
      if has_opinion_id do
        from(v in query, where: not is_nil(v.opinion_id))
      else
        query
      end

    query =
      if is_nil(twin) do
        query
      else
        from(v in query, where: v.twin == ^twin)
      end

    query
    |> filter_votes_by_country(author_country)
    |> Repo.all()
  end

  # Restricts a vote query to the authors of a given country. `nil` leaves the
  # query untouched, `:unknown` keeps votes whose author has no country.
  defp filter_votes_by_country(query, nil), do: query

  defp filter_votes_by_country(query, :unknown) do
    query
    |> join(:inner, [v], a in assoc(v, :author), as: :country_author)
    |> where([country_author: a], is_nil(a.country_id))
  end

  defp filter_votes_by_country(query, :eu) do
    query
    |> join(:inner, [v], a in assoc(v, :author), as: :country_author)
    |> where([country_author: a], a.country_id in ^Countries.eu_member_ids())
  end

  defp filter_votes_by_country(query, country_id) do
    query
    |> join(:inner, [v], a in assoc(v, :author), as: :country_author)
    |> where([country_author: a], a.country_id == ^country_id)
  end

  def count_by_response_map(statement_id, opts \\ []) do
    count_by_response(statement_id, opts)
    |> Enum.into(%{})
  end

  @doc """
  Returns the number of votes of a statement grouped by country and response.

  Example:
  > count_by_country_and_response(1)
  [{1, "Spain", :for, 4}, {1, "Spain", :against, 2}, {nil, nil, :abstain, 1}]
  """
  def count_by_country_and_response(statement_id) do
    from(v in Vote.current(),
      join: a in assoc(v, :author),
      left_join: c in assoc(a, :country),
      where: v.statement_id == ^statement_id,
      group_by: [a.country_id, c.name, v.answer],
      select: {a.country_id, c.name, v.answer, count(v.id)}
    )
    |> Repo.all()
  end

  def country_result_vote_rows(statement_id) do
    from(v in Vote.current(),
      join: a in assoc(v, :author),
      left_join: c in assoc(a, :country),
      left_join: o in assoc(v, :opinion),
      left_join: u in YouCongress.Accounts.User,
      on: u.author_id == v.author_id,
      where: v.statement_id == ^statement_id,
      select: %{
        answer: v.answer,
        direct: v.direct,
        author_country_id: a.country_id,
        author_country_name: c.name,
        opinion_date: o.date,
        source_url: o.source_url,
        source_text: o.source_text,
        opinion_id: o.id,
        opinion_user_id: o.user_id,
        has_user: not is_nil(u.id),
        user_email_confirmed: not is_nil(u.email_confirmed_at),
        user_phone_confirmed: not is_nil(u.phone_number_confirmed_at),
        user_phone_number: u.phone_number
      }
    )
    |> Repo.all()
  end

  def count_by_response_map_for_statements(statement_ids, opts \\ [])

  def count_by_response_map_for_statements([], _opts), do: %{}

  def count_by_response_map_for_statements(statement_ids, opts) when is_list(statement_ids) do
    has_opinion_id = Keyword.get(opts, :has_opinion_id, nil)

    base_query =
      from(v in Vote.current(),
        where: v.statement_id in ^statement_ids,
        group_by: [v.statement_id, v.answer],
        select: {v.statement_id, v.answer, count(v.id)}
      )

    query =
      case has_opinion_id do
        true -> from(v in base_query, where: not is_nil(v.opinion_id))
        false -> from(v in base_query, where: is_nil(v.opinion_id))
        _ -> base_query
      end

    query
    |> Repo.all()
    |> Enum.reduce(%{}, fn {statement_id, answer, count}, acc ->
      Map.update(acc, statement_id, %{answer => count}, &Map.put(&1, answer, count))
    end)
  end

  def count_with_opinion_source(statement_id, opts \\ []) do
    source_filter = Keyword.get(opts, :source_filter)
    answer = Keyword.get(opts, :answer)
    author_country = Keyword.get(opts, :author_country)

    base_query =
      from v in Vote.current(),
        join: o in YouCongress.Opinions.Opinion,
        on: v.opinion_id == o.id,
        where: v.statement_id == ^statement_id and not is_nil(v.opinion_id),
        select: count(v.id)

    query =
      case source_filter do
        :quotes ->
          from [v, o] in base_query, where: not (is_nil(o.source_url) and is_nil(o.source_text))

        :users ->
          from [v, o] in base_query, where: is_nil(o.source_url) and is_nil(o.source_text)

        _ ->
          base_query
      end

    query =
      if answer do
        from [v, o] in query, where: v.answer == ^answer
      else
        query
      end

    query
    |> filter_votes_by_country(author_country)
    |> Repo.one()
  end

  def list_top_sourced_statement_authors(statement_id, limit \\ 3) do
    from(a in Author,
      join: v in Vote,
      on: v.author_id == a.id,
      join: o in Opinion,
      on: v.opinion_id == o.id,
      where:
        v.statement_id == ^statement_id and not (is_nil(o.source_url) and is_nil(o.source_text)) and
          v.twin == false and o.twin == false and
          not is_nil(a.wikipedia_url) and a.wikipedia_url != "",
      order_by: [desc_nulls_last: a.followers_count, asc: a.name],
      limit: ^limit
    )
    |> Repo.all()
  end

  def count_by_response_map_by_source(statement_id, opts \\ []) do
    source_filter = Keyword.get(opts, :source_filter)
    author_country = Keyword.get(opts, :author_country)

    base_query =
      from v in Vote.current(),
        join: o in YouCongress.Opinions.Opinion,
        on: v.opinion_id == o.id,
        where: v.statement_id == ^statement_id and not is_nil(v.opinion_id),
        group_by: v.answer,
        select: {v.answer, count(v.answer)}

    query =
      case source_filter do
        :quotes ->
          from [v, o] in base_query, where: not (is_nil(o.source_url) and is_nil(o.source_text))

        :users ->
          from [v, o] in base_query, where: is_nil(o.source_url) and is_nil(o.source_text)

        _ ->
          base_query
      end

    query
    |> filter_votes_by_country(author_country)
    |> Repo.all()
    |> Enum.into(%{})
  end

  def count_by(opts) when is_list(opts) do
    base_query = from(v in Vote.current(), select: count(v.id))

    Enum.reduce(
      opts,
      base_query,
      fn
        {:statement_id, statement_id}, query ->
          where(query, [v], v.statement_id == ^statement_id)

        {:twin, twin}, query ->
          where(query, [v], v.twin == ^twin)

        {:direct, direct}, query ->
          where(query, [v], v.direct == ^direct)

        {:has_opinion_id, has_opinion_id}, query ->
          if has_opinion_id do
            where(query, [v], not is_nil(v.opinion_id))
          else
            where(query, [v], is_nil(v.opinion_id))
          end

        {:answer, answer}, query ->
          where(query, [v], v.answer == ^answer)

        {:author_country, author_country}, query ->
          filter_votes_by_country(query, author_country)

        _, query ->
          query
      end
    )
    |> Repo.one()
  end

  def get_current_user_vote(statement_id, author_id) do
    vote =
      Repo.get_by(Vote.current(), author_id: author_id, statement_id: statement_id)
      |> Repo.preload(:opinion)

    if vote && vote.origin == "inferred" do
      case Repo.get_by(YouCongress.Councils.Decision.current(),
             author_id: author_id,
             statement_id: statement_id
           ) do
        %{answer: answer} = decision when answer in ["for", "against"] ->
          %Vote{
            id: -decision.id,
            author_id: author_id,
            statement_id: statement_id,
            direct: false,
            origin: "delegated",
            answer: String.to_existing_atom(answer),
            opinion: nil,
            inserted_at: decision.inserted_at,
            updated_at: decision.updated_at
          }

        _ ->
          nil
      end
    else
      vote
    end
  end

  def get_vote_by_opinion_id(opinion_id) do
    Vote.current()
    |> where([v], v.opinion_id == ^opinion_id)
    |> Repo.one()
  end

  @doc """
  Returns an `%Ecto.Changeset{}` for tracking vote changes.

  ## Examples

      iex> change_vote(vote)
      %Ecto.Changeset{data: %Vote{}}

  """
  def public?(%Vote{} = _vote) do
    true
  end

  defp maybe_refresh_vote_side_effects_after_create({:ok, %Vote{} = vote} = result) do
    maybe_enqueue_direct_vote_deleguee_refresh(vote)
    enqueue_opinions_count_sync(vote)
    result
  end

  defp maybe_refresh_vote_side_effects_after_create(result), do: result

  defp maybe_refresh_vote_side_effects_after_update({:ok, %Vote{} = updated_vote} = result, vote) do
    maybe_enqueue_direct_vote_deleguee_refresh(vote, updated_vote)
    maybe_restore_delegated_vote_after_direct_vote_removal(vote, updated_vote)
    maybe_refresh_vote_verification_status(vote, updated_vote)
    enqueue_opinions_count_sync(vote, updated_vote)
    result
  end

  defp maybe_refresh_vote_side_effects_after_update(result, _vote), do: result

  defp maybe_endorse_vote({:ok, %Vote{} = vote} = result, user_id) do
    Endorsements.endorse_vote(vote, user_id)
    result
  end

  defp maybe_endorse_vote(result, _user_id), do: result

  defp endorsement_user_id(attrs) when is_map(attrs) do
    Map.get(attrs, :user_id) || Map.get(attrs, "user_id")
  end

  # When a vote starts pointing at a different opinion, its prior verifications
  # no longer apply. Recomputing scopes the cached status to the new opinion.
  defp maybe_refresh_vote_verification_status(
         %Vote{opinion_id: old_opinion_id},
         %Vote{opinion_id: new_opinion_id, id: id}
       )
       when old_opinion_id != new_opinion_id do
    YouCongress.VoteVerifications.update_vote_verification_status(id)
  end

  defp maybe_refresh_vote_verification_status(_vote, _updated_vote), do: :ok

  defp refresh_vote_side_effects_after_delete(vote) do
    maybe_enqueue_direct_vote_deleguee_refresh(vote)
    maybe_restore_delegated_vote_after_direct_vote_removal(vote, nil)
    enqueue_opinions_count_sync(vote)
  end

  defp enqueue_opinions_count_sync(%Vote{opinion_id: nil}), do: :ok

  defp enqueue_opinions_count_sync(%Vote{statement_id: statement_id}) do
    enqueue_opinions_count_sync(statement_id)
  end

  defp enqueue_opinions_count_sync(statement_id) when is_integer(statement_id) do
    %{"statement_id" => statement_id}
    |> SyncStatementOpinionsCountWorker.new()
    |> Oban.insert()
  end

  defp enqueue_opinions_count_sync(original_vote, updated_vote) do
    if original_vote.statement_id != updated_vote.statement_id or
         original_vote.opinion_id != updated_vote.opinion_id do
      [original_vote, updated_vote]
      |> Enum.reject(&is_nil(&1.opinion_id))
      |> Enum.map(& &1.statement_id)
      |> Enum.uniq()
      |> Enum.each(&enqueue_opinions_count_sync/1)
    end
  end

  defp maybe_enqueue_direct_vote_deleguee_refresh(%Vote{} = vote) do
    if vote.direct do
      DelegationVotes.enqueue_deleguees_for_delegate_statement(vote.author_id, vote.statement_id)
    end
  end

  defp maybe_enqueue_direct_vote_deleguee_refresh(%Vote{} = original_vote, %Vote{} = updated_vote) do
    [
      {original_vote.author_id, original_vote.statement_id, original_vote.direct},
      {updated_vote.author_id, updated_vote.statement_id, updated_vote.direct}
    ]
    |> Enum.filter(fn {_author_id, _statement_id, direct} -> direct end)
    |> Enum.map(fn {author_id, statement_id, _direct} -> {author_id, statement_id} end)
    |> Enum.uniq()
    |> Enum.each(fn {author_id, statement_id} ->
      DelegationVotes.enqueue_deleguees_for_delegate_statement(author_id, statement_id)
    end)
  end

  defp maybe_restore_delegated_vote_after_direct_vote_removal(
         %Vote{direct: false},
         _updated_vote
       ),
       do: :ok

  defp maybe_restore_delegated_vote_after_direct_vote_removal(
         %Vote{} = original_vote,
         %Vote{} = updated_vote
       ) do
    if !updated_vote.direct or
         updated_vote.author_id != original_vote.author_id or
         updated_vote.statement_id != original_vote.statement_id do
      DelegationVotes.update_author_statement_delegated_votes(
        original_vote.author_id,
        original_vote.statement_id
      )
    end
  end

  defp maybe_restore_delegated_vote_after_direct_vote_removal(%Vote{} = original_vote, nil) do
    DelegationVotes.update_author_statement_delegated_votes(
      original_vote.author_id,
      original_vote.statement_id
    )
  end

  defp provenance_attrs(attrs, vote \\ nil) do
    attrs = Map.new(attrs, fn {k, v} -> {to_string(k), v} end)

    actor =
      case endorsement_user_id(attrs) do
        nil -> nil
        id -> Repo.get(User, id)
      end

    author_id = attrs["author_id"] || previous_field(vote, :author_id)
    opinion_id = Map.get(attrs, "opinion_id", previous_field(vote, :opinion_id))
    opinion = if opinion_id, do: Repo.get(YouCongress.Opinions.Opinion, opinion_id)
    origin = vote_origin(attrs, actor, author_id, opinion, vote)

    attrs
    |> Map.put("origin", origin)
    |> Map.put(
      "cast_by_user_id",
      if(actor, do: actor.id, else: previous_field(vote, :cast_by_user_id))
    )
  end

  defp previous_field(nil, _key), do: nil
  defp previous_field(vote, key), do: Map.get(vote, key)
  defp vote_origin(%{"direct" => false}, _, _, _, _), do: "delegated"

  defp vote_origin(_attrs, %User{author_id: id}, author_id, _opinion, _vote) when id == author_id,
    do: "self_cast"

  defp vote_origin(_attrs, _actor, _author_id, _opinion, %{origin: "self_cast"}), do: "self_cast"

  defp vote_origin(_attrs, _actor, _author_id, opinion, vote) do
    if YouCongress.Opinions.Opinion.quote?(opinion),
      do: "inferred",
      else: previous_field(vote, :origin) || "legacy"
  end
end
