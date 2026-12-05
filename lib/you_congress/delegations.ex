defmodule YouCongress.Delegations do
  @moduledoc """
  The Delegations context.
  """

  import Ecto.Query, warn: false
  alias YouCongress.Repo

  alias YouCongress.Delegations.Delegation
  alias YouCongress.DelegationVotes
  alias YouCongress.Accounts.User
  alias YouCongress.Track

  def delegate_ids_by_deleguee_id(deleguee_id) do
    Repo.all(from d in Delegation, where: d.deleguee_id == ^deleguee_id, select: d.delegate_id)
  end

  @doc """
  Creates a delegation.

  ## Examples

      iex> create_delegation(%{field: value})
      {:ok, %Delegation{}}

      iex> create_delegation(%{field: bad_value})
      {:error, %Ecto.Changeset{}}

  """
  def create_delegation(attrs \\ %{}) do
    author_id = Map.get(attrs, :deleguee_id) || Map.get(attrs, "deleguee_id")

    YouCongress.Privacy.VotingConsent.with_author_consent(author_id, fn ->
      create_with_consent(attrs)
    end)
  end

  defp create_with_consent(attrs) do
    result =
      %Delegation{}
      |> Delegation.changeset(attrs)
      |> Repo.insert()

    case result do
      {:ok, delegation} ->
        with {:ok, _} <- sync_council(delegation, :add) do
          DelegationVotes.update_delegated_votes(%{
            deleguee_id: delegation.deleguee_id,
            delegate_id: delegation.delegate_id
          })

          {:ok, delegation}
        end

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  def create_delegation(%User{} = current_user, delegate_id) do
    with {:ok, delegation} <-
           create_delegation(%{deleguee_id: current_user.author_id, delegate_id: delegate_id}) do
      Track.event("Delegate", current_user)
      {:ok, delegation}
    end
  end

  @doc """
  Deletes a delegation.

  ## Examples

      iex> delete_delegation(%{deleguee_id: 1, delegate_id: 2})
      {:ok, %Delegation{}}

      iex> delete_delegation(%{deleguee_id: 3, delegate_id: 4})
      {:error, %Ecto.Changeset{}}
  """

  def delete_delegation(%{deleguee_id: deleguee_id, delegate_id: delegate_id}) do
    result =
      Repo.get_by(Delegation, deleguee_id: deleguee_id, delegate_id: delegate_id)
      |> Repo.delete()

    case result do
      {:ok, delegation} ->
        sync_council(delegation, :remove)

        DelegationVotes.update_delegated_votes(%{
          deleguee_id: delegation.deleguee_id,
          delegate_id: delegation.delegate_id
        })

        {:ok, delegation}

      {:error, changeset} ->
        {:error, changeset}
    end
  end

  def delete_delegation(%User{} = current_user, delegate_id) do
    with {:ok, delegation} <-
           delete_delegation(%{deleguee_id: current_user.author_id, delegate_id: delegate_id}) do
      Track.event("Remove Delegate", current_user)
      {:ok, delegation}
    end
  end

  @doc """
  Returns true if the deleguee has delegated to the delegate.
  """
  def delegating?(deleguee_id, delegate_id) do
    !!Repo.get_by(Delegation, deleguee_id: deleguee_id, delegate_id: delegate_id)
  end

  defp sync_council(delegation, action) do
    user = %User{author_id: delegation.deleguee_id}
    {:ok, council} = YouCongress.Councils.ensure(user.author_id)

    if action == :add do
      YouCongress.Councils.add_member(user, delegation.delegate_id)
    else
      attrs = YouCongress.Councils.editable(council)

      lists =
        Enum.map(attrs.lists, fn list ->
          if list.list_owner_id == user.author_id,
            do: %{
              list
              | members: Enum.reject(list.members, &(&1.author_id == delegation.delegate_id))
            },
            else: list
        end)

      YouCongress.Councils.save(user, %{attrs | lists: lists})
    end
  end
end
