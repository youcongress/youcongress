defmodule YouCongress.PendingActions do
  @moduledoc """
  Stores actions collected before authentication and applies them only after
  the user has proved control of their email address and confirmed they are 18 or over.
  """

  import Ecto.Query

  alias YouCongress.Accounts.User
  alias YouCongress.PendingActions.PendingRegistrationAction
  alias YouCongress.Reconsiderations
  alias YouCongress.Repo

  @valid_for_seconds 24 * 60 * 60

  def process(%User{} = user, nil), do: maybe_process_staged(user)

  def process(%User{} = user, pending_json) when is_binary(pending_json) do
    case Jason.decode(pending_json) do
      {:ok, payload} -> process(user, payload)
      _ -> {:error, :invalid_pending_actions}
    end
  end

  def process(%User{} = user, payload) when is_map(payload) do
    if voting_data?(payload) do
      YouCongress.Privacy.VotingConsent.with_consent(user, fn -> do_process(user, payload) end)
    else
      do_process(user, payload)
    end
  end

  def process(%User{}, _payload), do: {:error, :invalid_pending_actions}

  defp do_process(user, payload) do
    with :ok <- validate_payload(payload),
         {:ok, _pending_action} <- stage(user, payload) do
      maybe_process_staged(user)
    end
  end

  # Authentication must not carry a pre-consent vote in query strings, hidden
  # fields or OAuth session cookies. Preserve invitation references only.
  def without_voting_data(nil), do: nil

  def without_voting_data(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, payload} when is_map(payload) ->
        payload |> without_voting_data() |> Jason.encode!()

      _ ->
        nil
    end
  end

  def without_voting_data(payload) when is_map(payload) do
    payload
    |> Map.drop(["reconsideration", "council"])
    |> Map.put("votes", %{})
    |> Map.put("delegate_ids", [])
  end

  def without_voting_data(_), do: nil

  defp voting_data?(payload),
    do:
      Map.has_key?(payload, "reconsideration") or Map.has_key?(payload, "council") or
        (is_list(payload["delegate_ids"]) and payload["delegate_ids"] != []) or
        (is_map(payload["votes"]) and map_size(payload["votes"]) > 0)

  @doc "Applies and deletes a user's unexpired staged action after email confirmation."
  def process_staged(%User{id: user_id}) do
    Repo.transaction(fn ->
      user = Repo.one!(from u in User, where: u.id == ^user_id, lock: "FOR UPDATE")

      pending_action =
        PendingRegistrationAction
        |> where([action], action.user_id == ^user_id)
        |> lock("FOR UPDATE")
        |> Repo.one()

      process_locked(user, pending_action)
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp stage(%User{} = user, payload) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    timestamp = DateTime.to_naive(now)
    expires_at = DateTime.add(now, @valid_for_seconds, :second)

    %PendingRegistrationAction{}
    |> PendingRegistrationAction.changeset(%{
      user_id: user.id,
      payload: payload,
      expires_at: expires_at
    })
    |> Repo.insert(
      on_conflict: [set: [payload: payload, expires_at: expires_at, updated_at: timestamp]],
      conflict_target: [:user_id],
      returning: true
    )
  end

  defp maybe_process_staged(%User{email_confirmed_at: nil}), do: :ok
  defp maybe_process_staged(%User{} = user), do: process_staged(user)

  defp process_locked(_user, nil), do: :ok

  defp process_locked(%User{email_confirmed_at: nil}, _pending_action), do: :ok
  defp process_locked(%User{adult_confirmed_at: nil}, _pending_action), do: :ok

  defp process_locked(user, %PendingRegistrationAction{} = pending_action) do
    if voting_data?(pending_action.payload) && !YouCongress.Privacy.VotingConsent.accepted?(user),
      do: Repo.rollback(:voting_consent_required)

    if DateTime.compare(pending_action.expires_at, DateTime.utc_now()) == :gt do
      case process_payload(user, pending_action.payload) do
        :ok ->
          Repo.delete!(pending_action)
          :ok

        {:error, reason} ->
          Repo.rollback(reason)
      end
    else
      Repo.delete!(pending_action)
      :ok
    end
  end

  defp validate_payload(%{"council" => council}) when is_map(council), do: :ok

  defp validate_payload(%{"reconsideration" => reconsideration}) when is_map(reconsideration),
    do: :ok

  defp validate_payload(%{"delegate_ids" => delegate_ids, "votes" => votes})
       when is_list(delegate_ids) and is_map(votes),
       do: :ok

  defp validate_payload(%{"council_ref" => ref}) when is_binary(ref), do: :ok

  defp validate_payload(_payload), do: {:error, :invalid_pending_actions}

  defp process_payload(user, %{"council" => council} = payload) do
    case YouCongress.Councils.Draft.apply(user, council) do
      {:ok, _} -> YouCongress.Councils.Invitations.accept(user, payload["council_ref"])
      error -> error
    end
  end

  defp process_payload(user, %{"reconsideration" => reconsideration}) do
    case Reconsiderations.submit_pending(user, reconsideration) do
      {:ok, _responses} -> :ok
      {:error, :already_submitted} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp process_payload(user, %{"delegate_ids" => delegate_ids, "votes" => votes}) do
    with :ok <- create_delegations(user, delegate_ids),
         do: create_votes(user, votes)
  end

  defp process_payload(user, %{"council_ref" => ref}),
    do: YouCongress.Councils.Invitations.accept(user, ref)

  defp process_payload(_user, _payload), do: {:error, :invalid_pending_actions}

  defp create_delegations(user, delegate_ids) do
    Enum.reduce_while(delegate_ids, :ok, fn delegate_id, :ok ->
      result =
        if YouCongress.Delegations.delegating?(user.author_id, delegate_id) do
          :ok
        else
          case YouCongress.Delegations.create_delegation(user, delegate_id) do
            {:ok, _delegation} -> :ok
            {:error, reason} -> {:error, reason}
          end
        end

      case result do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp create_votes(user, votes) do
    Enum.reduce_while(votes, :ok, fn {_statement_id, vote_data}, :ok ->
      case create_pending_vote(user, vote_data) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp create_pending_vote(user, %{"answer" => answer} = vote_data)
       when answer in ["for", "against", "abstain"] do
    case YouCongress.Votes.create_or_update(%{
           statement_id: vote_data["statement_id"],
           answer: String.to_existing_atom(answer),
           author_id: user.author_id,
           user_id: user.id,
           direct: true
         }) do
      {:ok, _vote} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp create_pending_vote(_user, %{"answer" => answer}) when answer in [nil, ""], do: :ok
  defp create_pending_vote(_user, _vote_data), do: {:error, :invalid_pending_vote}
end
