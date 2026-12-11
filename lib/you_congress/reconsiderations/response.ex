defmodule YouCongress.Reconsiderations.Response do
  @moduledoc false

  use Ecto.Schema
  import Ecto.Changeset

  alias YouCongress.Authors.Author
  alias YouCongress.Opinions.Opinion
  alias YouCongress.Reconsiderations.Reconsideration
  alias YouCongress.Statements.Statement

  schema "reconsideration_responses" do
    field :cast_vote_id, :integer
    field :cast_vote_updated_at, :naive_datetime
    field :cast_vote_revision, :integer
    field :previous_vote, :map
    field :before_answer, Ecto.Enum, values: [:for, :against, :abstain]
    field :after_answer, Ecto.Enum, values: [:for, :against, :abstain]

    belongs_to :reconsideration, Reconsideration
    belongs_to :statement, Statement
    belongs_to :author, Author
    belongs_to :published_opinion, Opinion

    timestamps()
  end

  def changeset(response, attrs) do
    response
    |> cast(attrs, [
      :reconsideration_id,
      :statement_id,
      :author_id,
      :published_opinion_id,
      :cast_vote_id,
      :cast_vote_updated_at,
      :cast_vote_revision,
      :previous_vote,
      :before_answer,
      :after_answer
    ])
    |> validate_required([
      :reconsideration_id,
      :statement_id,
      :author_id,
      :before_answer,
      :after_answer
    ])
    |> unique_constraint([:reconsideration_id, :statement_id, :author_id],
      name: :reconsideration_responses_campaign_statement_author_index
    )
    |> unique_constraint(:published_opinion_id)
    |> foreign_key_constraint(:published_opinion_id)
  end
end
