defmodule YouCongress.Repo.Migrations.VersionReconsiderationResults do
  use Ecto.Migration

  def change do
    alter table(:reconsiderations) do
      add :results_version, :integer, null: false, default: 0
    end
  end
end
