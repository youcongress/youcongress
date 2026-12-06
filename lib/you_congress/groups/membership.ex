defmodule YouCongress.Groups.Membership do
  @moduledoc false
  use Ecto.Schema
  import Ecto.Changeset

  schema "group_memberships" do
    belongs_to :user, YouCongress.Accounts.User
    belongs_to :group, YouCongress.Groups.Group
    timestamps()
  end

  def changeset(membership, attrs) do
    membership
    |> cast(attrs, [:user_id, :group_id])
    |> validate_required([:user_id, :group_id])
    |> foreign_key_constraint(:user_id)
    |> foreign_key_constraint(:group_id)
    |> unique_constraint([:user_id, :group_id])
  end
end
