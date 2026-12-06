defmodule YouCongress.Groups do
  @moduledoc "Admin-created groups and voluntary user memberships."
  import Ecto.Query
  alias YouCongress.Accounts.User
  alias YouCongress.Groups.{Group, Membership}
  alias YouCongress.Repo

  def list_groups, do: Repo.all(from g in Group, order_by: [asc: g.name, asc: g.id])
  def get_group_by_slug!(slug), do: Repo.get_by!(Group, slug: slug)
  def change_group(group, attrs \\ %{}), do: Group.changeset(group, attrs)

  def create_group(%User{role: "admin"}, attrs) do
    %Group{} |> Group.changeset(attrs) |> Repo.insert()
  end

  def create_group(_, _), do: {:error, :forbidden}

  def member?(%User{id: user_id}, %Group{id: group_id}) do
    Repo.exists?(from m in Membership, where: m.user_id == ^user_id and m.group_id == ^group_id)
  end

  def member?(_, _), do: false

  def join_group(%User{} = user, %Group{} = group) do
    %Membership{}
    |> Membership.changeset(%{user_id: user.id, group_id: group.id})
    |> Repo.insert(on_conflict: :nothing, conflict_target: [:user_id, :group_id])
  end

  def join_group(_, _), do: {:error, :forbidden}

  def leave_group(%User{id: user_id}, %Group{id: group_id}) do
    Repo.delete_all(
      from m in Membership, where: m.user_id == ^user_id and m.group_id == ^group_id
    )

    :ok
  end

  def leave_group(_, _), do: {:error, :forbidden}
end
