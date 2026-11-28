defmodule YouCongress.Repo.Migrations.ResyncStatementOpinionsCounts do
  use Ecto.Migration

  def up do
    execute("""
    UPDATE statements AS statements
    SET opinions_count = counts.opinions_count
    FROM (
      SELECT
        statements.id AS statement_id,
        COUNT(votes.id) FILTER (WHERE votes.opinion_id IS NOT NULL) AS opinions_count
      FROM statements
      LEFT JOIN votes ON votes.statement_id = statements.id
      GROUP BY statements.id
    ) AS counts
    WHERE statements.id = counts.statement_id
      AND statements.opinions_count IS DISTINCT FROM counts.opinions_count
    """)
  end

  def down, do: :ok
end
