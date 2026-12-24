defmodule YouCongress.Repo.Migrations.AddReconsiderationCounts do
  use Ecto.Migration

  def change do
    create table(:reconsideration_counts, primary_key: false) do
      add :reconsideration_id, references(:reconsiderations, on_delete: :delete_all),
        primary_key: true

      add :stage, :string, primary_key: true
      add :total, :bigint, null: false
    end
  end
end
