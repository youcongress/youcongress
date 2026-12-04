defmodule YouCongress.Repo.Migrations.RefreshPublicCouncilPositions do
  use Ecto.Migration

  def up do
    # Cached decisions and explanations may contain private, uncommented votes.
    # Invalidate them immediately, then rebuild using public positions only.
    execute("UPDATE council_decisions SET council_version = -1, explanation = '{}'::jsonb")

    execute("""
    INSERT INTO oban_jobs (state, queue, worker, args, max_attempts, inserted_at, scheduled_at)
    SELECT 'available', 'default', 'YouCongress.Workers.RefreshCouncilWorker',
           jsonb_build_object('author_id', author_id), 20, NOW(), NOW()
    FROM councils
    """)
  end

  # Derived data can be recalculated, but private explanations must not be restored.
  def down, do: :ok
end
