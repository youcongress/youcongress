defmodule YouCongressWeb.PrivacyControllerTest do
  use YouCongressWeb.ConnCase, async: true

  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  import YouCongress.VotesFixtures

  test "requires authentication", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/settings/account-data.json")) == "/log_in"
  end

  test "exports only the signed-in account and does not expose credentials", %{conn: conn} do
    owner = user_fixture()
    other = user_fixture()
    statement = statement_fixture()
    own_vote = vote_fixture(%{author_id: owner.author_id, statement_id: statement.id})
    vote_fixture(%{author_id: other.author_id, statement_id: statement.id, answer: :against})

    {:ok, _} = YouCongress.Councils.add_member(owner, other.author_id)
    {:ok, _} = YouCongress.Councils.add_member(other, owner.author_id)

    conn =
      conn
      |> log_in_user(owner)
      |> get(~p"/settings/account-data.json?#{%{user_id: other.id, author_id: other.author_id}}")

    data = json_response(conn, 200)
    assert data["account"]["id"] == owner.id
    assert data["account"]["email"] == owner.email
    assert data["profile"]["id"] == owner.author_id
    assert [%{"id" => id, "answer" => "for"}] = data["votes"]
    assert id == own_vote.id
    assert Enum.all?(data["people_list_members"], &(&1["author_id"] == other.author_id))
    refute Map.has_key?(data["account"], "hashed_password")
    refute conn.resp_body =~ other.email
    refute conn.resp_body =~ "token_hash"
    assert get_resp_header(conn, "cache-control") == ["private, no-store"]

    assert get_resp_header(conn, "content-disposition") ==
             [~s(attachment; filename="youcongress-account.json")]
  end
end
