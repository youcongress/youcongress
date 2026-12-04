defmodule YouCongress.Privacy.VotingConsentTest do
  use YouCongress.DataCase, async: true
  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  import YouCongress.VotesFixtures
  alias YouCongress.{Accounts, PendingActions, Reconsiderations, Repo, Votes}
  alias YouCongress.Privacy.{AccountExport, VotingConsent, VotingConsentReceipt}

  test "only an explicit, current-version choice records consent and acceptance is idempotent" do
    user = user_fixture(%{voting_consented_at: nil})

    for choice <- [false, nil, "true"] do
      assert {:error, :consent_required} =
               VotingConsent.accept(user, choice, VotingConsent.version())
    end

    assert {:error, :consent_required} = VotingConsent.accept(user, true, "old")
    refute Repo.exists?(VotingConsentReceipt)
    {:ok, enabled} = VotingConsent.accept(user, true, VotingConsent.version())
    assert VotingConsent.accepted?(enabled)
    {:ok, repeated} = VotingConsent.accept(user, true, VotingConsent.version())
    assert repeated.voting_consented_at == enabled.voting_consented_at
    assert Repo.aggregate(VotingConsentReceipt, :count) == 1
    assert [%{statement: text}] = AccountExport.build(user).voting_consents
    assert text == VotingConsent.statement()
  end

  test "registration cannot mass-assign acceptance and age confirmation is not consent" do
    attrs =
      valid_user_attributes(%{
        voting_consented_at: NaiveDateTime.utc_now(),
        voting_consent_version: VotingConsent.version()
      })

    {:ok, %{user: user}} = Accounts.register_user(attrs, %{"name" => "New participant"})
    {:ok, user} = Accounts.confirm_adult_eligibility(user, true)
    refute VotingConsent.accepted?(user)
  end

  test "unconsented private votes and pending choices are rejected before being stored" do
    user = user_fixture(%{voting_consented_at: nil})
    statement = statement_fixture()

    attrs = %{
      author_id: user.author_id,
      statement_id: statement.id,
      answer: :for,
      user_id: user.id
    }

    assert {:error, :voting_consent_required} = Votes.create_vote(attrs)
    assert {:error, :voting_consent_required} = Votes.create_vote(Map.put(attrs, :opinion_id, ""))

    payload = %{
      "delegate_ids" => [],
      "votes" => %{"one" => %{"statement_id" => statement.id, "answer" => "for"}}
    }

    assert {:error, :voting_consent_required} = PendingActions.process(user, payload)
    refute Repo.exists?(YouCongress.PendingActions.PendingRegistrationAction)
    refute Votes.get_by(author_id: user.author_id, statement_id: statement.id)
  end

  test "withdrawal erases private data and rollback snapshots, preserving public records and other users" do
    user = user_fixture(%{voting_consented_at: nil})
    {:ok, user} = VotingConsent.accept(user, true, VotingConsent.version())
    statement = statement_fixture()

    previous =
      vote_fixture(%{
        author_id: user.author_id,
        statement_id: statement.id,
        answer: :against,
        direct: true
      })

    public_vote = public_vote_fixture(%{author_id: user.author_id})
    other_vote = vote_fixture(%{author_id: user_fixture().author_id})

    {:ok, campaign} =
      Reconsiderations.create_reconsideration(
        user,
        %{
          "title" => "Privacy test",
          "content_url" => "https://example.com/article",
          "content_type" => "article"
        },
        [statement.id],
        []
      )

    {:ok, _} =
      Reconsiderations.submit_response(
        campaign,
        user,
        %{to_string(statement.id) => %{"before" => "against", "after" => "for"}},
        []
      )

    assert [%{previous_vote: saved}] =
             Reconsiderations.responses_for_author(campaign.id, user.author_id)

    assert saved["answer"] == "against"
    {:ok, _} = VotingConsent.withdraw(user)
    refute VotingConsent.accepted?(Repo.reload!(user))
    assert Reconsiderations.responses_for_author(campaign.id, user.author_id) == []
    refute Repo.get(Votes.Vote, previous.id)
    assert Repo.get(Votes.Vote, public_vote.id)
    assert Repo.get(Votes.Vote, other_vote.id)

    assert {:error, :voting_consent_required} =
             Votes.create_vote(%{
               author_id: user.author_id,
               statement_id: statement.id,
               answer: :for
             })

    assert {:error, :voting_consent_required} =
             Reconsiderations.submit_response(
               campaign,
               user,
               %{to_string(statement.id) => %{"before" => "for", "after" => "against"}},
               []
             )

    assert {:error, :not_submitted} = Reconsiderations.remove_response(campaign, user)

    assert Enum.map(AccountExport.build(user).voting_consents, & &1.action) == [
             "accepted",
             "withdrawn"
           ]
  end

  test "Council refresh cannot recreate a private vote after withdrawal" do
    user = user_fixture()
    delegate = user_fixture()
    public = public_vote_fixture(%{author_id: delegate.author_id})
    {:ok, _} = YouCongress.Delegations.create_delegation(user, delegate.author_id)
    {:ok, _} = VotingConsent.withdraw(user)

    YouCongress.DelegationVotes.update_author_statement_delegated_votes(
      user.author_id,
      public.statement_id
    )

    refute Votes.get_by(author_id: user.author_id, statement_id: public.statement_id)
  end
end
