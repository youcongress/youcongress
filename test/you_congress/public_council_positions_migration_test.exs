defmodule YouCongress.PublicCouncilPositionsMigrationTest do
  use YouCongress.DataCase
  use Oban.Testing, repo: YouCongress.Repo

  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  import YouCongress.VotesFixtures

  alias YouCongress.{Councils, Votes}
  alias YouCongress.Councils.Decision
  alias YouCongress.Repo.Migrations.RefreshPublicCouncilPositions
  alias YouCongress.Workers.RefreshCouncilWorker

  test "invalidates private cached explanations and rebuilds without deleting direct votes" do
    owner = user_fixture()
    follower = user_fixture()
    statement = statement_fixture()
    direct = vote_fixture(%{author_id: owner.author_id, statement_id: statement.id})
    {:ok, council} = Councils.add_member(follower, owner.author_id)

    # Reproduce a cached decision written by the old private-vote calculation.
    decision = Repo.get_by!(Decision, author_id: follower.author_id, statement_id: statement.id)

    decision
    |> Ecto.Changeset.change(
      answer: "for",
      council_version: council.version,
      explanation: %{"private_answer" => "for"}
    )
    |> Repo.update!()

    vote_fixture(%{author_id: follower.author_id, statement_id: statement.id, direct: false})
    assert Votes.get_by(author_id: follower.author_id, statement_id: statement.id)

    Oban.Testing.with_testing_mode(:manual, fn ->
      unless Code.ensure_loaded?(RefreshPublicCouncilPositions) do
        Code.require_file(
          "../../priv/repo/migrations/20261204120000_refresh_public_council_positions.exs",
          __DIR__
        )
      end

      Ecto.Migration.Runner.run(
        Repo,
        Repo.config(),
        20_261_204_120_000,
        RefreshPublicCouncilPositions,
        :forward,
        :up,
        :up,
        log: false
      )

      invalidated = Repo.get!(Decision, decision.id)
      assert invalidated.council_version == -1
      assert invalidated.explanation == %{}
      refute Votes.get_by(author_id: follower.author_id, statement_id: statement.id)
      assert Votes.get_vote!(direct.id) == direct
      assert_enqueued(worker: RefreshCouncilWorker, args: %{author_id: follower.author_id})

      assert :ok == perform_job(RefreshCouncilWorker, %{author_id: follower.author_id})
      refute Votes.get_by(author_id: follower.author_id, statement_id: statement.id)
      assert is_nil(Repo.get!(Decision, decision.id).answer)
      assert Votes.get_vote!(direct.id) == direct
    end)
  end
end
