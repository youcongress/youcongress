defmodule YouCongress.Workers.SetAuthorTwitterFromWikidataWorkerTest do
  use YouCongress.DataCase
  use Oban.Testing, repo: YouCongress.Repo

  import Mock
  import YouCongress.AuthorsFixtures

  alias YouCongress.Wikidata
  alias YouCongress.Workers.SetAuthorTwitterFromWikidataWorker

  test "does not replace a stored X ID when Wikidata supplies a different one" do
    author = author_fixture(wikidata: "Q42", twitter_username: nil, twitter_id_str: "123")

    with_mock Wikidata,
      get_twitter: fn "Q42" -> {:ok, %{username: "unrelated", id_str: "456"}} end do
      assert :ok = perform_job(SetAuthorTwitterFromWikidataWorker, %{author_id: author.id})
      assert Repo.reload!(author) == author
    end
  end

  test "still fills missing X details for an unclaimed author" do
    author = author_fixture(wikidata: "Q42", twitter_username: nil)

    with_mock Wikidata,
      get_twitter: fn "Q42" -> {:ok, %{username: "handle", id_str: "123"}} end do
      Oban.Testing.with_testing_mode(:manual, fn ->
        assert :ok = perform_job(SetAuthorTwitterFromWikidataWorker, %{author_id: author.id})
      end)

      assert %{twitter_id_str: "123", twitter_username: "handle"} = Repo.reload!(author)
    end
  end
end
