defmodule YouCongress.Privacy.VotingConsentTest do
  use YouCongress.DataCase, async: true
  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  import YouCongress.VotesFixtures
  alias YouCongress.{Accounts, PendingActions, Reconsiderations, Repo, Votes}
  alias YouCongress.Privacy.{AccountExport, VotingConsent, VotingConsentReceipt}

  test "declining consent before the callback leaves an enclosing transaction usable" do
    user = user_fixture(%{voting_consented_at: nil})

    assert {:ok, :continued} =
             Repo.transaction(fn ->
               assert {:error, :voting_consent_required} =
                        VotingConsent.with_author_consent(user.author_id, fn ->
                          flunk("must not run without consent")
                        end)

               assert Repo.get!(Accounts.User, user.id)
               :continued
             end)
  end

  test "an error after a consented callback writes still rolls back those writes" do
    user = user_fixture()

    assert {:error, :failed} =
             VotingConsent.with_consent(user, fn ->
               Repo.update!(Ecto.Changeset.change(user, voting_consent_version: "changed"))
               {:error, :failed}
             end)

    assert Repo.reload!(user).voting_consent_version == VotingConsent.version()
  end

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

  test "one approval covers Council saves, public-list assignments and legacy delegations" do
    user = user_fixture(%{voting_consented_at: nil})
    delegate = user_fixture()
    {:ok, council} = YouCongress.Councils.ensure(user.author_id)
    attrs = YouCongress.Councils.editable(council)
    fallback = hd(council.lists)

    {:ok, source} =
      YouCongress.PeopleLists.create(delegate, %{
        name: "Published choices",
        public: true,
        members: [%{author_id: delegate.author_id}]
      })

    assert {:error, :voting_consent_required} = YouCongress.Councils.save(user, attrs)

    assert {:error, :voting_consent_required} =
             YouCongress.Delegations.create_delegation(%{
               deleguee_id: user.author_id,
               delegate_id: delegate.author_id
             })

    assert {:error, :voting_consent_required} =
             YouCongress.PeopleLists.use_for_council(
               user,
               source.id,
               fallback.id,
               council.version,
               false
             )

    assert {:error, :voting_consent_required} =
             YouCongress.PeopleLists.create(user, %{
               name: "Private delegation",
               link_council: true,
               members: [%{author_id: delegate.author_id}]
             })

    assert {:error, :voting_consent_required} =
             YouCongress.PeopleLists.update(user, fallback.people_list_id, %{
               version: fallback.list_version,
               members: [%{author_id: delegate.author_id}]
             })

    for payload <- [
          %{"council" => attrs},
          %{"delegate_ids" => [delegate.author_id], "votes" => %{}}
        ] do
      assert {:error, :voting_consent_required} = PendingActions.process(user, payload)
    end

    assert YouCongress.Councils.delegate_ids(user.author_id) == []
    refute YouCongress.Delegations.delegating?(user.author_id, delegate.author_id)
    refute Repo.exists?(YouCongress.PendingActions.PendingRegistrationAction)

    {:ok, enabled} = VotingConsent.accept(user, true, VotingConsent.version())
    assert {:ok, council} = YouCongress.Councils.save(enabled, attrs)

    assert {:ok, _} =
             YouCongress.PeopleLists.use_for_council(
               enabled,
               source.id,
               fallback.id,
               council.version,
               false
             )

    assert {:ok, _} = YouCongress.Delegations.create_delegation(enabled, user_fixture().author_id)
    assert VotingConsent.statement() =~ "My Council delegations"
    assert Repo.aggregate(VotingConsentReceipt, :count) == 1
  end

  test "the shorter wording preserves existing Council consent and its withdrawal record" do
    version = "private-voting-and-council-2026-12-05"

    user =
      user_fixture() |> Ecto.Changeset.change(voting_consent_version: version) |> Repo.update!()

    assert VotingConsent.accepted?(user)
    assert {:error, :consent_required} = VotingConsent.accept(user, true, version)
    assert {:ok, _} = VotingConsent.withdraw(user)
    receipt = Repo.get_by!(VotingConsentReceipt, user_id: user.id, action: "withdrawn")
    assert receipt.version == version
    assert receipt.statement =~ "I explicitly consent"
    assert receipt.statement =~ "My Council delegations"
  end

  test "earlier consent does not silently expand and its withdrawal receipt retains its scope" do
    user = user_fixture()
    old_version = "private-voting-2026-12-04"
    old_statement = "Earlier private votes and Reconsider consent"
    user = Repo.update!(Ecto.Changeset.change(user, voting_consent_version: old_version))

    Repo.insert!(%VotingConsentReceipt{
      user_id: user.id,
      action: "accepted",
      version: old_version,
      statement: old_statement
    })

    refute VotingConsent.accepted?(user)
    assert {:error, :voting_consent_required} = VotingConsent.with_consent(user, fn -> :ok end)
    assert {:ok, _} = VotingConsent.withdraw(user)
    receipt = Repo.get_by!(VotingConsentReceipt, user_id: user.id, action: "withdrawn")
    assert receipt.version == old_version
    assert receipt.statement == old_statement
    assert {:ok, enabled} = VotingConsent.accept(user, true, VotingConsent.version())
    assert VotingConsent.accepted?(enabled)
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
    council = YouCongress.Councils.get(user.author_id)
    private_ids = Enum.map(council.lists, & &1.people_list_id)

    {:ok, public_list} =
      YouCongress.PeopleLists.create(user, %{
        name: "Published independently",
        public: true,
        members: [%{author_id: delegate.author_id}]
      })

    attrs = YouCongress.Councils.editable(council)
    [first | rest] = attrs.lists

    {:ok, _} =
      YouCongress.Councils.save(user, %{
        attrs
        | lists: [Map.put(first, :people_list_id, public_list.id) | rest]
      })

    {:ok, _} = VotingConsent.withdraw(user)

    assert YouCongress.Councils.delegate_ids(user.author_id) == []
    assert %{answer: nil, lists: []} = YouCongress.Councils.explain(council, public.statement_id)
    refute YouCongress.Delegations.delegating?(user.author_id, delegate.author_id)
    for id <- tl(private_ids), do: refute(Repo.get(YouCongress.Councils.PeopleList, id))
    assert Repo.get(YouCongress.Councils.PeopleList, public_list.id)
    assert [%{author_id: id}] = YouCongress.PeopleLists.get(public_list.id, user).members
    assert id == delegate.author_id

    assert :ok =
             YouCongress.Workers.RefreshCouncilWorker.perform(%Oban.Job{
               args: %{"author_id" => user.author_id}
             })

    YouCongress.DelegationVotes.update_author_statement_delegated_votes(
      user.author_id,
      public.statement_id
    )

    refute Votes.get_by(author_id: user.author_id, statement_id: public.statement_id)

    refute Repo.get_by(YouCongress.Councils.Decision,
             author_id: user.author_id,
             statement_id: public.statement_id
           )

    assert YouCongress.Councils.delegate_ids(user.author_id) == []

    assert {:error, :voting_consent_required} =
             YouCongress.Councils.add_member(user, delegate.author_id)

    assert {:error, :voting_consent_required} =
             YouCongress.Delegations.create_delegation(user, delegate.author_id)
  end
end
