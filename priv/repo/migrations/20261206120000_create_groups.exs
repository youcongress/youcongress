defmodule YouCongress.Repo.Migrations.CreateGroups do
  use Ecto.Migration

  def change do
    create table(:groups) do
      add :name, :string, null: false
      add :slug, :string, null: false
      timestamps()
    end

    create unique_index(:groups, [:slug])

    create table(:group_memberships) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :group_id, references(:groups, on_delete: :delete_all), null: false
      timestamps()
    end

    create unique_index(:group_memberships, [:user_id, :group_id])
    create index(:group_memberships, [:group_id])

    alter table(:reconsiderations) do
      add :group_id, references(:groups, on_delete: :nilify_all)
    end

    create index(:reconsiderations, [:group_id])
  end
end
