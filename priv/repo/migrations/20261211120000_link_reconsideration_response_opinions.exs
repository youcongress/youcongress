defmodule YouCongress.Repo.Migrations.LinkReconsiderationResponseOpinions do
  use Ecto.Migration

  def change do
    alter table(:reconsideration_responses) do
      add :published_opinion_id, references(:opinions, on_delete: :nilify_all)
    end

    create unique_index(:reconsideration_responses, [:published_opinion_id])
  end
end
