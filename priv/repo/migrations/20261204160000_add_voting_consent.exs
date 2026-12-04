defmodule YouCongress.Repo.Migrations.AddVotingConsent do
  use Ecto.Migration

  def change do
    alter table(:users) do
      add :voting_consented_at, :naive_datetime
      add :voting_consent_version, :string
    end

    create table(:voting_consent_receipts) do
      add :user_id, references(:users, on_delete: :delete_all), null: false
      add :action, :string, null: false
      add :version, :string, null: false
      add :statement, :text, null: false
      timestamps(updated_at: false)
    end

    create index(:voting_consent_receipts, [:user_id])
  end
end
