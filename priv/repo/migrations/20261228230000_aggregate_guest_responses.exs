defmodule YouCongress.Repo.Migrations.AggregateGuestResponses do
  use Ecto.Migration

  def up do
    create table(:reconsideration_guest_totals, primary_key: false) do
      add :reconsideration_id, references(:reconsiderations, on_delete: :delete_all),
        primary_key: true

      add :counters, :map, null: false, default: %{}
    end

    # No foreign keys, answer data, account IDs or submission timestamps.
    create table(:reconsideration_receipt_uses, primary_key: false) do
      add :digest, :binary, primary_key: true
      add :purge_on, :date, null: false
    end

    create index(:reconsideration_receipt_uses, [:purge_on])

    create table(:reconsideration_published_results, primary_key: false) do
      add :reconsideration_id, references(:reconsiderations, on_delete: :delete_all),
        primary_key: true

      add :results, :map, null: false
    end

    execute "LOCK TABLE reconsideration_responses IN ACCESS EXCLUSIVE MODE"

    execute """
    WITH participants AS (
      SELECT reconsideration_id, count(distinct anonymous_token_hash) AS total,
             count(distinct anonymous_token_hash) FILTER (WHERE before_answer <> after_answer) AS changed
      FROM reconsideration_responses WHERE author_id IS NULL GROUP BY reconsideration_id
    ), transitions AS (
      SELECT reconsideration_id, concat(statement_id, ':', before_answer, ':', after_answer) AS cell,
             count(*) AS n
      FROM reconsideration_responses WHERE author_id IS NULL GROUP BY reconsideration_id, cell
    )
    INSERT INTO reconsideration_guest_totals (reconsideration_id, counters)
    SELECT p.reconsideration_id, jsonb_build_object('total', p.total, 'changed', p.changed)
           || jsonb_object_agg(t.cell, t.n)
    FROM participants p JOIN transitions t USING (reconsideration_id)
    GROUP BY p.reconsideration_id, p.total, p.changed
    """

    execute "DELETE FROM reconsideration_responses WHERE author_id IS NULL"
    execute "DELETE FROM rate_limits WHERE scope = 'reconsider_anonymous'"
    drop constraint(:reconsideration_responses, :reconsideration_response_owner)

    alter table(:reconsideration_responses) do
      remove :anonymous_token_hash
      remove :anonymous_consent_version
      modify :author_id, :bigint, null: false
    end
  end

  def down do
    raise "Individual guest answers cannot be reconstructed from anonymous totals"
  end
end
