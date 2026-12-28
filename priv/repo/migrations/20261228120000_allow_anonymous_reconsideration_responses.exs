defmodule YouCongress.Repo.Migrations.AllowAnonymousReconsiderationResponses do
  use Ecto.Migration

  def change do
    alter table(:reconsideration_responses) do
      modify :author_id, :bigint, null: true, from: {:bigint, null: false}
      add :anonymous_token_hash, :binary
      add :anonymous_consent_version, :string
    end

    create constraint(:reconsideration_responses, :reconsideration_response_owner,
             check: """
             (author_id IS NOT NULL AND anonymous_token_hash IS NULL AND anonymous_consent_version IS NULL)
             OR (author_id IS NULL AND anonymous_token_hash IS NOT NULL
                 AND octet_length(anonymous_token_hash) = 32 AND anonymous_consent_version IS NOT NULL
                 AND published_opinion_id IS NULL AND cast_vote_id IS NULL AND previous_vote IS NULL)
             """
           )

    create unique_index(
             :reconsideration_responses,
             [:reconsideration_id, :anonymous_token_hash, :statement_id],
             name: :reconsideration_responses_anonymous_index
           )
  end
end
