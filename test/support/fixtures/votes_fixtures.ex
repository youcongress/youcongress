defmodule YouCongress.VotesFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `YouCongress.Votes` context.
  """

  import YouCongress.AuthorsFixtures
  import YouCongress.StatementsFixtures

  import YouCongress.OpinionsFixtures
  alias YouCongress.Votes

  @doc """
  Generate a vote.
  """
  def vote_fixture(attrs \\ %{}, generate_opinion \\ false) do
    generate_opinion = if generate_opinion, do: true, else: nil
    statement_id = attrs[:statement_id] || statement_fixture().id

    attrs =
      attrs
      |> Enum.into(%{
        author_id: author_fixture().id,
        statement_id: statement_id,
        answer: :for
      })

    {attrs, _opinion} = add_opinion_if_not_present(attrs, statement_id, generate_opinion)
    {:ok, vote} = Votes.create_vote(attrs)

    vote
  end

  @doc "Generate a self-cast vote made public by its author's comment."
  def public_vote_fixture(attrs \\ %{}) do
    author_id = attrs[:author_id] || author_fixture().id
    statement_id = attrs[:statement_id] || statement_fixture().id

    opinion =
      opinion_fixture(%{
        author_id: author_id,
        statement_id: statement_id,
        source_url: nil,
        twin: false
      })

    attrs
    |> Enum.into(%{author_id: author_id, statement_id: statement_id, origin: "self_cast"})
    |> Map.put(:opinion_id, opinion.id)
    |> vote_fixture()
  end

  @doc """
  Create enough opinion-votes for a statement to meet the 20+ quotes threshold
  required by the home page feed queries.
  """
  def fill_statement_with_quotes(statement_id, count \\ 20) do
    Enum.each(1..count, fn _ ->
      author = author_fixture()
      opinion = YouCongress.OpinionsFixtures.opinion_fixture(%{author_id: author.id})
      {:ok, _} = YouCongress.Opinions.add_opinion_to_statement(opinion, statement_id)

      {:ok, _} =
        Votes.create_vote(%{
          author_id: author.id,
          statement_id: statement_id,
          opinion_id: opinion.id,
          answer: :for
        })
    end)
  end

  defp add_opinion_if_not_present(attrs, statement_id, generate_opinion) do
    if !generate_opinion || attrs[:opinion_id] do
      {attrs, nil}
    else
      opinion =
        opinion_fixture(%{
          statement_id: statement_id,
          author_id: attrs[:author_id],
          twin: !!attrs[:twin]
        })

      attrs = attrs |> Map.put(:opinion_id, opinion.id)
      {attrs, opinion}
    end
  end
end
