defmodule YouCongressWeb.MCPServer.VotesToolsTest do
  use YouCongress.DataCase, async: false

  import Mock
  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  import YouCongress.VotesFixtures
  import YouCongress.OpinionsFixtures

  alias YouCongress.Accounts
  alias YouCongress.Votes
  alias YouCongressWeb.MCPServer.VotesCreate
  alias YouCongressWeb.MCPServer.VotesEdit
  alias YouCongressWeb.MCPServer.VotesVerify

  @missing_key_message "API key is required. Pass ?key=YOUR_KEY in the MCP request URL."
  @invalid_key_message "The provided API key is invalid. Create a new key in Settings > API."
  @not_found_message "Vote not found."

  describe "VotesCreate.execute/2" do
    test "API credentials do not substitute for private voting consent" do
      owner = user_fixture(%{voting_consented_at: nil})
      api_key = api_key_fixture(owner)
      statement = statement_fixture()

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:error, message}, ^frame} =
                 VotesCreate.execute(
                   %{statement_id: statement.id, author_id: owner.author_id, answer: "for"},
                   frame
                 )

        assert message =~ "Enable voting"
      end)

      refute Votes.get_by(statement_id: statement.id, author_id: owner.author_id)
    end

    test "creates a vote when authenticated and authorized" do
      owner = user_fixture()
      api_key = api_key_fixture(owner)
      statement = statement_fixture()

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:json, %{vote: payload}}, ^frame} =
                 VotesCreate.execute(
                   %{
                     statement_id: statement.id,
                     author_id: owner.author_id,
                     answer: "against"
                   },
                   frame
                 )

        assert payload.statement_id == statement.id
        assert payload.author_id == owner.author_id
        assert payload.answer == "against"
      end)

      vote = Votes.get_by(%{statement_id: statement.id, author_id: owner.author_id})
      assert vote.direct
      refute vote.twin
      assert vote.answer == :against
    end

    test "returns missing-key error when no API key is provided" do
      owner = user_fixture()
      statement = statement_fixture()

      with_mocked_response_and_key(nil, fn frame ->
        assert {:reply, {:error, @missing_key_message}, ^frame} =
                 VotesCreate.execute(
                   %{statement_id: statement.id, author_id: owner.author_id, answer: "for"},
                   frame
                 )
      end)
    end

    test "returns invalid-key error when API key token is unknown" do
      owner = user_fixture()
      statement = statement_fixture()

      with_mocked_response_and_key("invalid-token", fn frame ->
        assert {:reply, {:error, @invalid_key_message}, ^frame} =
                 VotesCreate.execute(
                   %{statement_id: statement.id, author_id: owner.author_id, answer: "for"},
                   frame
                 )
      end)
    end

    test "returns forbidden when caller cannot create the vote" do
      owner = user_fixture()
      other_user = user_fixture()
      api_key = api_key_fixture(other_user)
      statement = statement_fixture()

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:error, "Your account is not allowed to create this vote."}, ^frame} =
                 VotesCreate.execute(
                   %{statement_id: statement.id, author_id: owner.author_id, answer: "for"},
                   frame
                 )
      end)

      assert Votes.get_by(%{statement_id: statement.id, author_id: owner.author_id}) == nil
    end

    test "returns duplicate error if the author already voted for the statement" do
      owner = user_fixture()
      api_key = api_key_fixture(owner)
      vote = vote_fixture(%{author_id: owner.author_id, answer: :for})

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:error, "This author already has a vote for the selected statement."},
                ^frame} =
                 VotesCreate.execute(
                   %{
                     statement_id: vote.statement_id,
                     author_id: vote.author_id,
                     answer: "against"
                   },
                   frame
                 )
      end)

      assert Votes.get_by(%{statement_id: vote.statement_id, author_id: vote.author_id}).id ==
               vote.id
    end
  end

  describe "VotesEdit.execute/2" do
    test "updates a vote when authenticated and authorized" do
      owner = user_fixture()
      api_key = api_key_fixture(owner)
      vote = vote_fixture(%{author_id: owner.author_id, answer: :for})

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:json, %{vote: payload}}, ^frame} =
                 VotesEdit.execute(
                   %{
                     statement_id: vote.statement_id,
                     author_id: vote.author_id,
                     answer: "against"
                   },
                   frame
                 )

        assert payload.vote_id == vote.id
        assert payload.statement_id == vote.statement_id
        assert payload.author_id == vote.author_id
        assert payload.answer == "against"
      end)

      assert Votes.get_by(%{statement_id: vote.statement_id, author_id: vote.author_id}).answer ==
               :against
    end

    test "returns an error when no updatable fields are provided" do
      owner = user_fixture()
      api_key = api_key_fixture(owner)
      vote = vote_fixture(%{author_id: owner.author_id})

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:error, "Provide at least one field to update: answer."}, ^frame} =
                 VotesEdit.execute(
                   %{statement_id: vote.statement_id, author_id: vote.author_id},
                   frame
                 )
      end)
    end

    test "returns missing-key error when no API key is provided" do
      vote = vote_fixture()

      with_mocked_response_and_key(nil, fn frame ->
        assert {:reply, {:error, @missing_key_message}, ^frame} =
                 VotesEdit.execute(
                   %{
                     statement_id: vote.statement_id,
                     author_id: vote.author_id,
                     answer: "against"
                   },
                   frame
                 )
      end)
    end

    test "returns invalid-key error when API key token is unknown" do
      vote = vote_fixture()

      with_mocked_response_and_key("invalid-token", fn frame ->
        assert {:reply, {:error, @invalid_key_message}, ^frame} =
                 VotesEdit.execute(
                   %{
                     statement_id: vote.statement_id,
                     author_id: vote.author_id,
                     answer: "against"
                   },
                   frame
                 )
      end)
    end

    test "returns forbidden when caller cannot edit the target vote" do
      owner = user_fixture()
      other_user = user_fixture()
      api_key = api_key_fixture(other_user)
      vote = vote_fixture(%{author_id: owner.author_id, answer: :for})

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:error, "Your account is not allowed to edit this vote."}, ^frame} =
                 VotesEdit.execute(
                   %{
                     statement_id: vote.statement_id,
                     author_id: vote.author_id,
                     answer: "against"
                   },
                   frame
                 )
      end)

      assert Votes.get_by(%{statement_id: vote.statement_id, author_id: vote.author_id}).answer ==
               :for
    end

    test "returns forbidden when editing another user's vote opinion" do
      owner = user_fixture()
      other_user = user_fixture()
      api_key = api_key_fixture(other_user)
      statement = statement_fixture()

      opinion =
        opinion_fixture(%{
          author_id: owner.author_id,
          user_id: owner.id,
          source_url: nil,
          twin: false
        })

      vote =
        vote_fixture(%{
          author_id: owner.author_id,
          statement_id: statement.id,
          opinion_id: opinion.id,
          answer: :for
        })

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:error, "Your account is not allowed to edit this vote."}, ^frame} =
                 VotesEdit.execute(
                   %{
                     statement_id: vote.statement_id,
                     author_id: vote.author_id,
                     answer: "against"
                   },
                   frame
                 )
      end)

      assert Votes.get_by(%{statement_id: vote.statement_id, author_id: vote.author_id}).answer ==
               :for
    end

    test "allows editing when the vote opinion belongs to the caller" do
      owner = user_fixture()
      api_key = api_key_fixture(owner)
      statement = statement_fixture()

      opinion =
        opinion_fixture(%{
          author_id: owner.author_id,
          user_id: owner.id,
          source_url: nil,
          twin: false
        })

      vote =
        vote_fixture(%{
          author_id: owner.author_id,
          statement_id: statement.id,
          opinion_id: opinion.id,
          answer: :for
        })

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:json, %{vote: payload}}, ^frame} =
                 VotesEdit.execute(
                   %{
                     statement_id: vote.statement_id,
                     author_id: vote.author_id,
                     answer: "against"
                   },
                   frame
                 )

        assert payload.vote_id == vote.id
        assert payload.statement_id == vote.statement_id
        assert payload.author_id == vote.author_id
        assert payload.answer == "against"
      end)

      assert Votes.get_by(%{statement_id: vote.statement_id, author_id: vote.author_id}).answer ==
               :against
    end

    test "returns deterministic not-found error for a missing vote" do
      owner = user_fixture()
      api_key = api_key_fixture(owner)

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply, {:error, @not_found_message}, ^frame} =
                 VotesEdit.execute(%{statement_id: -1, author_id: -1, answer: "against"}, frame)
      end)
    end
  end

  describe "VotesVerify.execute/2" do
    test "returns a deterministic error when the linked quote author does not match the vote author" do
      admin = admin_fixture()
      other_user = user_fixture()
      api_key = api_key_fixture(admin)
      statement = statement_fixture()

      mismatched_quote =
        opinion_fixture(%{
          author_id: other_user.author_id,
          user_id: other_user.id
        })

      vote =
        vote_fixture(%{
          author_id: admin.author_id,
          statement_id: statement.id,
          opinion_id: mismatched_quote.id,
          answer: :for
        })

      with_mocked_response_and_key(api_key.token, fn frame ->
        assert {:reply,
                {:error,
                 "Cannot verify this vote: the linked quote belongs to a different author than the vote."},
                ^frame} =
                 VotesVerify.execute(
                   %{
                     vote_id: vote.id,
                     status: "ai_verified",
                     comment: "Correct vote",
                     model: "claude-opus-4.6"
                   },
                   frame
                 )
      end)
    end
  end

  defp api_key_fixture(user) do
    {:ok, api_key} = Accounts.create_api_key_for_user(user, %{"name" => "CLI", "scope" => :write})
    api_key
  end

  defp with_mocked_response_and_key(key, fun) do
    with_mocks([
      {Anubis.Server.Response, [],
       [
         tool: fn -> :tool end,
         json: fn :tool, data -> {:json, data} end,
         error: fn :tool, message -> {:error, message} end
       ]}
    ]) do
      frame = %Anubis.Server.Frame{
        context: %Anubis.Server.Context{headers: %{"authorization" => "Bearer #{key}"}}
      }

      fun.(frame)
    end
  end
end
