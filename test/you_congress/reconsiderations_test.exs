defmodule YouCongress.ReconsiderationsTest do
  use YouCongress.DataCase, async: true
  use Oban.Testing, repo: YouCongress.Repo

  import YouCongress.AccountsFixtures
  import YouCongress.AuthorsFixtures
  import YouCongress.StatementsFixtures

  alias YouCongress.Accounts
  alias YouCongress.Authors
  alias YouCongress.Delegations
  alias YouCongress.Opinions
  alias YouCongress.Reconsiderations
  alias YouCongress.Votes

  setup do
    {:ok, creator} =
      user_fixture()
      |> Accounts.update_role("creator")

    username = "alice_#{System.unique_integer([:positive])}" |> String.slice(0, 15)

    {:ok, creator_author} =
      creator.author_id
      |> Authors.get_author!()
      |> Authors.update_author(%{username: username})

    creator = %{creator | author: creator_author}
    participant = user_fixture()
    delegate = author_fixture(%{name: "Featured guest"})
    first_statement = statement_fixture(%{title: "The first proposal should pass"})
    second_statement = statement_fixture(%{title: "The second proposal should pass"})

    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        creator,
        %{
          "title" => "A case worth reconsidering",
          "description" => "Watch and reflect.",
          "content_url" => "https://example.com/watch",
          "content_type" => "video"
        },
        [first_statement.id, second_statement.id],
        [delegate.id]
      )

    %{
      creator: creator,
      participant: participant,
      delegate: delegate,
      first_statement: first_statement,
      second_statement: second_statement,
      reconsideration: reconsideration
    }
  end

  describe "aggregate-only guest voting" do
    alias YouCongress.Reconsiderations.{Guest, GuestLimiter, Response}

    setup c do
      %{
        time: System.system_time(:second),
        request: Ecto.UUID.generate(),
        answers: %{
          to_string(c.first_statement.id) => %{"before" => "against", "after" => "for"},
          to_string(c.second_statement.id) => %{"before" => "for", "after" => "against"}
        }
      }
    end

    test "complete pairs only, no comments, individuals, votes, or accounts", c do
      page = c.reconsideration
      users = Repo.aggregate(Accounts.User, :count)
      votes = Repo.aggregate(Votes.Vote, :count)
      first = to_string(c.first_statement.id)

      for answers <- [
            Map.delete(c.answers, first),
            put_in(c.answers, [first, "comment"], "secret"),
            put_in(c.answers, [first, "after"], "bad")
          ] do
        assert {:error, :invalid_answers} = Guest.save(page, answers, c.request, c.time)
      end

      assert {:ok, receipt} = Guest.save(page, c.answers, c.request, c.time)
      assert {:ok, duplicate} = Guest.save(page, c.answers, c.request, c.time)
      assert Repo.aggregate(Accounts.User, :count) == users
      assert Repo.aggregate(Votes.Vote, :count) == votes
      refute Repo.exists?(Response)

      assert Guest.counters(page.id) == %{
               "total" => 1,
               "changed" => 1,
               "#{first}:against:for" => 1,
               "#{c.second_statement.id}:for:against" => 1
             }

      assert Guest.restore(page.id, receipt) == {:ok, c.answers}
      assert {:error, :invalid_receipt} = Guest.remove(page.id + 1, receipt)
      assert {:error, :invalid_receipt} = Guest.remove(page.id, receipt <> "bad")

      updated = put_in(c.answers, [first, "after"], "against")
      assert {:ok, replacement} = Guest.save(page, updated, Ecto.UUID.generate(), c.time, receipt)
      assert {:error, :spent} = Guest.remove(page.id, duplicate)
      assert {:error, :spent} = Guest.save(page, c.answers, c.request, c.time)
      assert Guest.counters(page.id)["total"] == 1
      assert Guest.counters(page.id)["#{first}:against:against"] == 1
      assert {:ok, :removed} = Guest.remove(page.id, replacement)
      assert {:error, :spent} = Guest.remove(page.id, replacement)
      assert Guest.counters(page.id) == %{}
    end

    test "deleting results is admin-only and invalidates old receipts and retries", c do
      page = c.reconsideration
      admin = admin_fixture()
      {:ok, receipt} = Guest.save(page, c.answers, c.request, c.time)
      {:ok, _} = Reconsiderations.submit_response(page, c.participant, c.answers, [c.delegate.id])
      votes = Repo.all(Votes.Vote)

      {:ok, other} =
        Reconsiderations.create_reconsideration(
          c.creator,
          %{
            "title" => "Another page",
            "content_url" => "https://example.com/other",
            "content_type" => "article"
          },
          [c.first_statement.id, c.second_statement.id],
          []
        )

      {:ok, other_receipt} = Guest.save(other, c.answers, c.request, c.time)
      {:ok, _} = Reconsiderations.submit_response(other, c.creator, c.answers, [])

      for user <- [nil, c.creator, c.participant] do
        assert {:error, :forbidden} = Reconsiderations.delete_all_results(user, page)
      end

      assert Reconsiderations.stats(page).total_participants == 2
      assert {:ok, 1} = Reconsiderations.delete_all_results(admin, page)
      assert Reconsiderations.stats(page).total_participants == 0
      refute Repo.get_by(Reconsiderations.DelegateSelection, reconsideration_id: page.id)
      assert Reconsiderations.stats(other).total_participants == 2
      assert Guest.restore(other.id, other_receipt) == {:ok, c.answers}
      assert Delegations.delegating?(c.participant.author_id, c.delegate.id)
      assert length(votes) == 2
      for vote <- votes, do: assert(Repo.get!(Votes.Vote, vote.id).answer == vote.answer)
      assert {:error, :stale_results} = Guest.save(page, c.answers, c.request, c.time)

      fresh = Reconsiderations.get_reconsideration!(page.id)
      assert {:ok, new_receipt} = Guest.save(fresh, c.answers, c.request, c.time)
      assert {:error, :invalid_receipt} = Guest.restore(page.id, receipt)
      assert {:error, :invalid_receipt} = Guest.remove(page.id, receipt)

      assert {:error, :invalid_receipt} =
               Guest.save(fresh, c.answers, Ecto.UUID.generate(), c.time, receipt)

      assert {:error, :invalid_receipt} =
               Reconsiderations.claim_anonymous(fresh, c.participant, receipt, nil)

      assert {:error, :stale_results} = Reconsiderations.delete_all_results(admin, page)
      assert {:ok, _} = Reconsiderations.submit_response(fresh, c.participant, c.answers, [])
      assert Reconsiderations.stats(fresh).total_participants == 2
      assert {:ok, :removed} = Guest.remove(page.id, new_receipt)
    end

    test "guest throttling is independent per action and page", c do
      page = c.reconsideration.id
      for _ <- 1..20, do: assert(GuestLimiter.allowed?("192.0.2.1", page, "save"))
      refute GuestLimiter.allowed?("192.0.2.1", page, "save")
      assert GuestLimiter.allowed?("192.0.2.1", page, "remove")
      assert GuestLimiter.allowed?("192.0.2.1", page + 1, "save")
      assert GuestLimiter.allowed?("192.0.2.2", page, "save")
    end

    test "old retry requests expire and cleanup preserves current redemption markers", c do
      page = c.reconsideration
      assert {:error, :invalid_answers} = Guest.save(page, c.answers, c.request, c.time - 601)
      {:ok, receipt} = Guest.save(page, c.answers, c.request, c.time)
      assert {:ok, :removed} = Guest.remove(page.id, receipt)

      Repo.insert_all("reconsideration_receipt_uses", [
        %{digest: :crypto.strong_rand_bytes(32), purge_on: Date.utc_today()}
      ])

      assert {1, _} = Guest.prune()
      assert {:error, :spent} = Guest.remove(page.id, receipt)
    end

    test "transfer rechecks eligibility and rolls back both redemption and subtraction on failure",
         c do
      page = c.reconsideration
      {:ok, token} = Guest.save(page, c.answers, c.request, c.time)
      unconsented = user_fixture(%{voting_consented_at: nil})
      underage = user_fixture(%{adult_confirmed_at: nil})

      assert {:error, :voting_consent_required} =
               Reconsiderations.claim_anonymous(page, unconsented, token, nil)

      assert {:error, :account_incomplete} =
               Reconsiderations.claim_anonymous(page, underage, token, nil)

      assert {:error, :incomplete_answers} =
               Reconsiderations.claim_anonymous(page, c.participant, token, %{})

      assert Guest.restore(page.id, token) == {:ok, c.answers}
      assert Guest.counters(page.id)["total"] == 1
      assert {:ok, [_, _]} = Reconsiderations.claim_anonymous(page, c.participant, token, nil)
      assert Guest.counters(page.id) == %{}
      assert Reconsiderations.stats(page).counts == %{"all" => 1, "phone" => 1}
      assert {:error, :spent} = Reconsiderations.claim_anonymous(page, c.creator, token, nil)
      refute Reconsiderations.participated?(page.id, c.creator.author_id)

      assert Votes.get_by(author_id: c.participant.author_id, statement_id: c.first_statement.id).answer ==
               :for
    end

    test "explicit transfer keeps the existing account vote and removes only the duplicate", c do
      page = c.reconsideration
      {:ok, token} = Guest.save(page, c.answers, c.request, c.time)
      original = put_in(c.answers, [to_string(c.first_statement.id), "after"], "abstain")
      {:ok, _} = Reconsiderations.submit_response(page, c.participant, original, [])

      assert {:ok, :kept_account} =
               Reconsiderations.claim_anonymous(page, c.participant, token, nil)

      assert Guest.counters(page.id) == %{}
      assert Reconsiderations.stats(page).total_participants == 1

      assert Votes.get_by(author_id: c.participant.author_id, statement_id: c.first_statement.id).answer ==
               :abstain
    end

    test "every segment is available before voting and tracks the first response", c do
      page = c.reconsideration
      empty = Reconsiderations.result_stats(page)
      assert Enum.sort(Map.keys(empty)) == Enum.sort(Reconsiderations.segments())
      assert Enum.all?(empty, fn {_, stats} -> stats.total_participants == 0 end)

      {:ok, token} = Guest.save(page, c.answers, c.request, c.time)
      first = Reconsiderations.result_stats(page)
      assert first["all"].total_participants == 1
      assert first["anonymous"].changed_percent == 100
      assert first["all"].statements == first["anonymous"].statements
      assert Enum.all?(first["email"].statements, &(&1.transitions == []))

      unchanged =
        Map.new(c.answers, fn {id, answer} -> {id, %{answer | "after" => answer["before"]}} end)

      {:ok, edited} = Guest.save(page, unchanged, Ecto.UUID.generate(), c.time, token)
      assert Reconsiderations.result_stats(page)["all"].changed_percent == 0
      assert Reconsiderations.result_stats(page)["all"].total_participants == 1

      {:ok, _} = Reconsiderations.claim_anonymous(page, c.participant, edited, nil)
      transferred = Reconsiderations.result_stats(page)
      assert transferred["anonymous"].total_participants == 0
      assert transferred["phone"].total_participants == 1
      assert transferred["all"].total_participants == 1

      {:ok, :removed} = Reconsiderations.remove_response(page, c.participant)
      assert Reconsiderations.result_stats(page) == empty
    end

    test "all participants are counted once and verification groups update with the account", c do
      page = c.reconsideration
      assert {:ok, _} = Guest.save(page, c.answers, c.request, c.time)

      email =
        c.participant |> Ecto.Changeset.change(phone_number_confirmed_at: nil) |> Repo.update!()

      unchanged =
        Map.new(c.answers, fn {id, answer} -> {id, %{answer | "after" => answer["before"]}} end)

      assert {:ok, _} = Reconsiderations.submit_response(page, email, unchanged, [])

      assert {:ok, _} =
               Reconsiderations.submit_response(page, c.creator, c.answers, [c.delegate.id])

      stats = Reconsiderations.stats(page)
      assert stats.counts == %{"all" => 3, "anonymous" => 1, "email" => 1, "phone" => 1}
      assert stats.changed_participants == 2
      assert stats.changed_percent == 67
      assert Enum.all?(stats.statements, &(&1.total == 3 and &1.changed == 2))
      assert Reconsiderations.stats(page, "email").changed_participants == 0
      assert Reconsiderations.stats(page, "phone").changed_participants == 1
      anonymous = Reconsiderations.stats(page, "anonymous")
      assert anonymous.changed_participants == 1
      assert Enum.all?(anonymous.statements, &(&1.total == 1 and length(&1.transitions) == 1))
      assert hd(anonymous.delegates).count == 0
      assert {:ok, _} = Accounts.confirm_user_phone(email)
      assert Reconsiderations.stats(page, "phone").total_participants == 2
      assert Reconsiderations.stats(page, "email").total_participants == 0
    end
  end

  test "records historical answers, current votes, and selected delegates", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "against", "after" => "for"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    assert {:ok, saved} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [context.delegate.id]
             )

    assert length(saved) == 2

    first_vote =
      Votes.get_by(
        author_id: context.participant.author_id,
        statement_id: context.first_statement.id
      )

    assert first_vote.answer == :for
    assert first_vote.direct

    historical =
      Reconsiderations.responses_for_author(
        context.reconsideration.id,
        context.participant.author_id
      )

    first_response = Enum.find(historical, &(&1.statement_id == context.first_statement.id))
    assert first_response.before_answer == :against
    assert first_response.after_answer == :for

    assert Delegations.delegating?(context.participant.author_id, context.delegate.id)

    stats = Reconsiderations.stats(context.reconsideration)
    assert stats.total_participants == 1
    assert stats.changed_participants == 1
    assert stats.changed_percent == 100

    assert stats.delegates == [
             %{
               author_id: context.delegate.id,
               author: context.delegate,
               count: 1,
               percent: 100
             }
           ]

    assert Enum.find(stats.statements, &(&1.statement_id == context.first_statement.id)).changed ==
             1

    assert Enum.find(stats.statements, &(&1.statement_id == context.second_statement.id)).changed ==
             0

    first_statement_stats =
      Enum.find(stats.statements, &(&1.statement_id == context.first_statement.id))

    assert first_statement_stats.transitions == [
             %{
               statement_id: context.first_statement.id,
               before_answer: :against,
               after_answer: :for,
               count: 1,
               percent: 100
             }
           ]
  end

  test "removing a response also removes its current votes and selected delegates", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "against", "after" => "for"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "against"}
    }

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [context.delegate.id]
             )

    assert {:ok, :removed} =
             Reconsiderations.remove_response(context.reconsideration, context.participant)

    refute Reconsiderations.participated?(
             context.reconsideration.id,
             context.participant.author_id
           )

    assert Reconsiderations.responses_for_author(
             context.reconsideration.id,
             context.participant.author_id
           ) == []

    assert Votes.get_by(
             author_id: context.participant.author_id,
             statement_id: context.first_statement.id
           ) == nil

    assert Votes.get_by(
             author_id: context.participant.author_id,
             statement_id: context.second_statement.id
           ) == nil

    refute Delegations.delegating?(context.participant.author_id, context.delegate.id)
    assert Reconsiderations.stats(context.reconsideration).total_participants == 0
  end

  test "counts only delegations selected through this Reconsider page", context do
    participant_with_existing_delegation = user_fixture()

    assert {:ok, _} =
             Delegations.create_delegation(
               participant_with_existing_delegation,
               context.delegate.id
             )

    responses = %{
      to_string(context.first_statement.id) => %{"before" => "against", "after" => "for"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [context.delegate.id]
             )

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               participant_with_existing_delegation,
               responses,
               []
             )

    assert [%{author_id: delegate_id, count: 1, percent: 50}] =
             Reconsiderations.stats(context.reconsideration).delegates

    assert delegate_id == context.delegate.id
  end

  test "groups every participant's before and after combination per statement", context do
    second_participant = user_fixture()

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               %{
                 to_string(context.first_statement.id) => %{
                   "before" => "against",
                   "after" => "for"
                 },
                 to_string(context.second_statement.id) => %{
                   "before" => "for",
                   "after" => "for"
                 }
               },
               []
             )

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               second_participant,
               %{
                 to_string(context.first_statement.id) => %{
                   "before" => "for",
                   "after" => "for"
                 },
                 to_string(context.second_statement.id) => %{
                   "before" => "abstain",
                   "after" => "against"
                 }
               },
               []
             )

    first_statement_stats =
      context.reconsideration
      |> Reconsiderations.stats()
      |> Map.fetch!(:statements)
      |> Enum.find(&(&1.statement_id == context.first_statement.id))

    assert first_statement_stats.transitions == [
             %{
               statement_id: context.first_statement.id,
               before_answer: :for,
               after_answer: :for,
               count: 1,
               percent: 50
             },
             %{
               statement_id: context.first_statement.id,
               before_answer: :against,
               after_answer: :for,
               count: 1,
               percent: 50
             }
           ]
  end

  test "finds a page only under its creator username", context do
    found =
      Reconsiderations.get_reconsideration_by_username_and_slug!(
        String.upcase(context.creator.author.username),
        context.reconsideration.slug
      )

    assert found.id == context.reconsideration.id

    assert_raise Ecto.NoResultsError, fn ->
      Reconsiderations.get_reconsideration_by_username_and_slug!(
        "someone_else",
        context.reconsideration.slug
      )
    end
  end

  test "only accepts one completed response per author", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "for"},
      to_string(context.second_statement.id) => %{"before" => "against", "after" => "against"}
    }

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               []
             )

    assert {:error, :already_submitted} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               []
             )
  end

  test "rejects incomplete answers and accepts any existing author as a delegate", context do
    incomplete = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "against"}
    }

    assert {:error, :incomplete_answers} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               incomplete,
               []
             )

    complete = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "against"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    unlisted_author = author_fixture()

    assert {:ok, _responses} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               complete,
               [unlisted_author.id]
             )

    assert Delegations.delegating?(context.participant.author_id, unlisted_author.id)

    assert Enum.any?(
             Reconsiderations.stats(context.reconsideration).delegates,
             &(&1.author_id == unlisted_author.id and &1.count == 1)
           )
  end

  test "rejects delegate IDs that do not identify an author", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "against"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    assert {:error, :invalid_delegates} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [-1]
             )
  end

  test "creates new delegate profiles from X, Wikipedia, or name and bio", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "against"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    x_username = "trust_#{System.unique_integer([:positive])}" |> String.slice(0, 15)
    wiki_name = "Trust_Person_#{System.unique_integer([:positive])}"
    named_person = "Community expert #{System.unique_integer([:positive])}"

    new_people = [
      %{"x" => "https://x.com/#{x_username}"},
      %{"wikipedia_url" => "https://en.wikipedia.org/wiki/#{wiki_name}"},
      %{"name" => named_person, "bio" => "A trusted local subject-matter expert."}
    ]

    assert {:ok, _responses} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [],
               nil,
               new_people
             )

    x_author = Authors.get_author_by(twitter_username: x_username)

    wiki_author =
      Authors.get_author_by(wikipedia_url: "https://en.wikipedia.org/wiki/#{wiki_name}")

    named_author = Authors.get_author_by(name: named_person)

    assert x_author.twin_origin == false
    assert wiki_author.name == String.replace(wiki_name, "_", " ")
    assert named_author.bio == "A trusted local subject-matter expert."

    stats = Reconsiderations.stats(context.reconsideration)

    assert Enum.all?([x_author.id, wiki_author.id, named_author.id], fn author_id ->
             Enum.any?(stats.delegates, &(&1.author_id == author_id and &1.count == 1))
           end)
  end

  test "reuses identity matches and rejects conflicting X and Wikipedia identities", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "against"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    x_author = author_fixture(twitter_username: "existing_trust")

    assert {:ok, _responses} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [],
               nil,
               [%{"x" => "@EXISTING_TRUST"}]
             )

    assert Delegations.delegating?(context.participant.author_id, x_author.id)

    other_participant = user_fixture()

    wikipedia_author =
      author_fixture(wikipedia_url: "https://en.wikipedia.org/wiki/Other_Trust_Person")

    assert {:error, {:invalid_person, message}} =
             Reconsiderations.submit_response(
               context.reconsideration,
               other_participant,
               responses,
               [],
               nil,
               [
                 %{
                   "x" => "existing_trust",
                   "wikipedia_url" => wikipedia_author.wikipedia_url
                 }
               ]
             )

    assert message =~ "different people"
    refute Reconsiderations.participated?(context.reconsideration.id, other_participant.author_id)
  end

  test "validates new-person routes and rolls profile creation back with the response", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "against"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    assert {:error, {:invalid_person, _message}} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [],
               nil,
               [%{"name" => "Missing bio"}]
             )

    rolled_back_name = "Rolled back #{System.unique_integer([:positive])}"

    assert {:error, :invalid_list} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.participant,
               responses,
               [],
               999_999_999,
               [%{"name" => rolled_back_name, "bio" => "Should not remain in the database."}]
             )

    assert Authors.get_author_by(name: rolled_back_name) == nil
  end

  test "blocked users cannot create people through a Reconsider response", context do
    {:ok, blocked_participant} = Accounts.update_role(context.participant, "blocked")

    responses = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "against"},
      to_string(context.second_statement.id) => %{"before" => "for", "after" => "for"}
    }

    assert {:error, :forbidden} =
             Reconsiderations.submit_response(
               context.reconsideration,
               blocked_participant,
               responses,
               [],
               nil,
               [%{"name" => "Blocked creation", "bio" => "Must not be created."}]
             )

    assert Authors.get_author_by(name: "Blocked creation") == nil
  end

  test "generated slugs stay valid at a word boundary and when the title has no letters or digits",
       context do
    prefix = String.duplicate("a", 69)
    title = prefix <> " and more"

    for {title, expected_slug} <- [{title, prefix}, {title, prefix <> "-2"}, {"?!", "reconsider"}] do
      attrs = %{
        "title" => title,
        "content_url" => "https://example.com/read",
        "content_type" => "article"
      }

      assert {:ok, page} =
               Reconsiderations.create_reconsideration(
                 context.creator,
                 attrs,
                 [context.first_statement.id],
                 []
               )

      assert page.title == title
      assert page.slug == expected_slug
    end
  end

  test "creates a page from shareable statement and author references", context do
    attrs = %{
      "title" => "A referenced experience",
      "content_url" => "https://example.com/read",
      "content_type" => "article",
      "statement_refs" => "https://youcongress.org/p/#{context.first_statement.slug}",
      "delegate_refs" => "https://youcongress.org/a/#{context.delegate.id}"
    }

    assert {:ok, reconsideration} = Reconsiderations.create_from_refs(context.creator, attrs)

    assert Enum.map(reconsideration.reconsideration_statements, & &1.statement_id) == [
             context.first_statement.id
           ]

    assert Enum.map(reconsideration.delegates, & &1.author_id) == [context.delegate.id]
  end

  test "queues a notification with the creator name and page URL", context do
    Oban.Testing.with_testing_mode(:manual, fn ->
      assert {:ok, reconsideration} =
               Reconsiderations.create_reconsideration(
                 context.creator,
                 %{
                   "title" => "A newly created page",
                   "content_url" => "https://example.com/newly-created",
                   "content_type" => "article"
                 },
                 [context.first_statement.id],
                 []
               )

      assert_enqueued(
        worker: YouCongress.Workers.ReconsiderationCreatedNotificationWorker,
        args: %{
          "creator_name" => context.creator.author.name,
          "reconsideration_url" =>
            YouCongressWeb.Endpoint.url() <>
              "/@#{context.creator.author.username}/r/#{reconsideration.slug}"
        }
      )
    end)
  end

  test "rejects experiences with more than three statements", context do
    third_statement = statement_fixture(%{title: "The third proposal should pass"})
    fourth_statement = statement_fixture(%{title: "The fourth proposal should pass"})

    assert {:error, "Choose between one and three statements."} =
             Reconsiderations.create_reconsideration(
               context.creator,
               %{
                 "title" => "Too many questions",
                 "content_url" => "https://example.com/too-many",
                 "content_type" => "article"
               },
               [
                 context.first_statement.id,
                 context.second_statement.id,
                 third_statement.id,
                 fourth_statement.id
               ],
               []
             )
  end

  test "pending authenticated actions save the complete Reconsider submission", context do
    pending =
      Jason.encode!(%{
        delegate_ids: [],
        votes: %{},
        reconsideration: %{
          slug: context.reconsideration.slug,
          responses: %{
            context.first_statement.id => %{before: "against", after: "for"},
            context.second_statement.id => %{before: "for", after: "for"}
          },
          delegate_ids: [context.delegate.id]
        }
      })

    assert :ok = YouCongress.PendingActions.process(context.participant, pending)

    assert Reconsiderations.participated?(
             context.reconsideration.id,
             context.participant.author_id
           )

    assert Delegations.delegating?(context.participant.author_id, context.delegate.id)
  end

  test "pending authenticated actions create a staged person", context do
    new_name = "Pending expert #{System.unique_integer([:positive])}"

    pending =
      Jason.encode!(%{
        delegate_ids: [],
        votes: %{},
        reconsideration: %{
          slug: context.reconsideration.slug,
          responses: %{
            context.first_statement.id => %{before: "against", after: "for"},
            context.second_statement.id => %{before: "for", after: "for"}
          },
          delegate_ids: [],
          new_people: [%{name: new_name, bio: "Added before authentication."}]
        }
      })

    assert :ok = YouCongress.PendingActions.process(context.participant, pending)

    author = Authors.get_author_by(name: new_name)
    assert author
    assert Delegations.delegating?(context.participant.author_id, author.id)
  end

  test "silently ignores a self-delegation selected before login", context do
    responses = %{
      to_string(context.first_statement.id) => %{"before" => "for", "after" => "for"},
      to_string(context.second_statement.id) => %{"before" => "against", "after" => "against"}
    }

    creator_as_participant = context.creator

    {:ok, reconsideration_with_creator} =
      Reconsiderations.create_reconsideration(
        context.creator,
        %{
          "title" => "An explicitly listed creator",
          "content_url" => "https://example.com/creator",
          "content_type" => "article"
        },
        [context.first_statement.id, context.second_statement.id],
        [context.creator.author_id]
      )

    assert {:ok, _} =
             Reconsiderations.submit_response(
               reconsideration_with_creator,
               creator_as_participant,
               responses,
               [creator_as_participant.author_id]
             )

    refute Delegations.delegating?(
             creator_as_participant.author_id,
             creator_as_participant.author_id
           )
  end

  test "removing a response preserves a later independent vote and pre-existing council selection",
       context do
    user = context.participant
    {:ok, _} = YouCongress.Councils.add_member(user, context.delegate.id)

    responses = %{
      to_string(context.first_statement.id) => %{
        "before" => "against",
        "after" => "for",
        "comment" => "I changed my mind after reading."
      },
      to_string(context.second_statement.id) => %{"before" => "against", "after" => "for"}
    }

    {:ok, saved} =
      Reconsiderations.submit_response(context.reconsideration, user, responses, [
        context.delegate.id
      ])

    published_response = Enum.find(saved, &(&1.statement_id == context.first_statement.id))
    assert Opinions.get_opinion(published_response.published_opinion_id)

    {:ok, _} =
      Votes.create_or_update(%{
        user_id: user.id,
        author_id: user.author_id,
        statement_id: context.first_statement.id,
        direct: true,
        answer: :abstain
      })

    {:ok, _} = Reconsiderations.remove_response(context.reconsideration, user)

    assert %{answer: :abstain, opinion_id: nil} =
             Votes.get_by(author_id: user.author_id, statement_id: context.first_statement.id)

    refute Opinions.get_opinion(published_response.published_opinion_id)

    assert context.delegate.id in YouCongress.Councils.delegate_ids(user.author_id)
  end

  test "removing overlapping Reconsider responses deletes only their own opinions", context do
    statement_id = context.first_statement.id

    {:ok, other_page} =
      Reconsiderations.create_reconsideration(
        context.creator,
        %{
          "title" => "Another reconsideration of the same statement",
          "content_url" => "https://example.com/another",
          "content_type" => "article"
        },
        [statement_id],
        []
      )

    for remove_first_page_first? <- [true, false] do
      user = user_fixture()

      original =
        YouCongress.VotesFixtures.public_vote_fixture(%{
          author_id: user.author_id,
          statement_id: statement_id,
          answer: :abstain
        })

      first_answers = %{
        statement_id => %{"before" => "abstain", "after" => "for", "comment" => "First page"},
        context.second_statement.id => %{"before" => "for", "after" => "for"}
      }

      {:ok, responses} =
        Reconsiderations.submit_response(context.reconsideration, user, first_answers, [])

      first_response = Enum.find(responses, &(&1.statement_id == statement_id))

      second_answers = %{
        statement_id => %{"before" => "for", "after" => "against", "comment" => "Second page"}
      }

      {:ok, [second_response]} =
        Reconsiderations.submit_response(other_page, user, second_answers, [])

      first = {context.reconsideration, first_response}
      second = {other_page, second_response}

      [{removed_page, removed_response}, {remaining_page, remaining_response}] =
        if remove_first_page_first?, do: [first, second], else: [second, first]

      assert {:ok, :removed} = Reconsiderations.remove_response(removed_page, user)
      refute Opinions.get_opinion(removed_response.published_opinion_id)
      assert Votes.get_vote!(original.id).opinion_id == remaining_response.published_opinion_id

      assert {:ok, :removed} = Reconsiderations.remove_response(remaining_page, user)
      refute Opinions.get_opinion(remaining_response.published_opinion_id)
      assert Votes.get_vote!(original.id).opinion_id == original.opinion_id
      assert Votes.get_vote!(original.id).answer == :abstain
    end
  end

  test "removing a response restores the previous inferred position's provenance", context do
    user = context.participant

    prior =
      YouCongress.Repo.insert!(%Votes.Vote{
        author_id: user.author_id,
        statement_id: context.first_statement.id,
        answer: :against,
        origin: "inferred"
      })

    responses = %{
      to_string(context.first_statement.id) => %{"before" => "against", "after" => "for"},
      to_string(context.second_statement.id) => %{"before" => "against", "after" => "for"}
    }

    {:ok, _} = Reconsiderations.submit_response(context.reconsideration, user, responses, [])
    {:ok, _} = Reconsiderations.remove_response(context.reconsideration, user)
    restored = Votes.get_by(author_id: user.author_id, statement_id: context.first_statement.id)
    assert restored.id == prior.id
    assert restored.answer == :against
    assert restored.origin == "inferred"
    assert is_nil(restored.cast_by_user_id)
  end

  test "a private response cannot change an existing public vote or its comment", context do
    user = context.participant

    public_vote =
      YouCongress.VotesFixtures.public_vote_fixture(%{
        author_id: user.author_id,
        statement_id: context.first_statement.id,
        answer: :against
      })

    responses = %{
      to_string(context.first_statement.id) => %{"before" => "against", "after" => "for"},
      to_string(context.second_statement.id) => %{"before" => "against", "after" => "for"}
    }

    assert {:ok, saved} =
             Reconsiderations.submit_response(context.reconsideration, user, responses, [])

    response = Enum.find(saved, &(&1.statement_id == context.first_statement.id))
    assert response.after_answer == :for
    assert is_nil(response.cast_vote_id)
    assert is_nil(response.previous_vote)
    assert Votes.get_vote!(public_vote.id) == public_vote

    assert {:ok, :removed} = Reconsiderations.remove_response(context.reconsideration, user)
    assert Votes.get_vote!(public_vote.id) == public_vote
  end
end
