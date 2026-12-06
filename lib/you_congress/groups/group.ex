defmodule YouCongress.Groups.Group do
  @moduledoc "A named group that users can choose to join."
  use Ecto.Schema
  import Ecto.Changeset

  schema "groups" do
    field :name, :string
    field :slug, :string
    timestamps()
  end

  def changeset(group, attrs) do
    group
    |> cast(attrs, [:name, :slug])
    |> update_change(:name, &String.trim/1)
    |> update_change(:slug, &String.downcase(String.trim(&1)))
    |> validate_required([:name, :slug])
    |> validate_length(:name, max: 180)
    |> validate_length(:slug, max: 180)
    |> validate_format(:slug, ~r/^[a-z0-9]+(?:-[a-z0-9]+)*$/)
    |> validate_exclusion(:slug, ["new"])
    |> unique_constraint(:slug)
  end
end
