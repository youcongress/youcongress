defmodule YouCongress.ReconsiderationsManagementTest do
  use YouCongress.DataCase, async: true
  import YouCongress.AccountsFixtures
  import YouCongress.ReconsiderationsFixtures
  alias YouCongress.Groups
  alias YouCongress.Reconsiderations
  alias YouCongress.Reconsiderations.Reconsideration

  setup do
    admin = admin_fixture()
    user = user_fixture()
    owned = reconsideration_fixture(user)
    other = reconsideration_fixture(admin, %{published: false})
    %{admin: admin, user: user, owned: owned, other: other}
  end

  test "creator scope excludes participation and includes unpublished pages", %{
    admin: admin,
    user: user,
    owned: owned,
    other: other
  } do
    statement_id = hd(other.reconsideration_statements).statement_id

    {:ok, _} =
      Reconsiderations.submit_response(
        other,
        user,
        %{to_string(statement_id) => %{"before" => "for", "after" => "for"}},
        []
      )

    assert %{records: [%{id: id}], total: 1} =
             Reconsiderations.list_created_reconsiderations(user)

    assert id == owned.id
    result = Reconsiderations.list_created_reconsiderations(admin)
    assert Enum.map(result.records, & &1.id) == [other.id, owned.id]
    assert Enum.any?(result.records, &(!&1.published))

    assert %{records: []} =
             Reconsiderations.list_created_reconsiderations(%{user | author_id: nil})

    assert {:error, :forbidden} = Reconsiderations.list_created_reconsiderations(nil)
  end

  test "pagination is stable for tied timestamps and clamps invalid pages", %{
    user: user,
    owned: owned
  } do
    for n <- 1..26 do
      Repo.insert!(%Reconsideration{
        title: "Page #{n}",
        slug: "page-#{n}",
        creator_id: user.author_id,
        content_url: "https://example.com/article",
        content_type: :article,
        inserted_at: ~N[2030-01-01 00:00:00]
      })
    end

    first = Reconsiderations.list_created_reconsiderations(user, "1")
    second = Reconsiderations.list_created_reconsiderations(user, "2")
    assert first.total == 27
    assert first.total_pages == 2
    assert length(first.records) == 25
    assert length(second.records) == 2
    assert List.last(second.records).id == owned.id
    ids = Enum.map(first.records ++ second.records, & &1.id)
    assert ids == Enum.sort(ids, :desc)
    assert length(Enum.uniq(ids)) == 27

    for invalid <- [nil, "oops", "0", "-3"] do
      assert Reconsiderations.list_created_reconsiderations(user, invalid).page == 1
    end

    assert Reconsiderations.list_created_reconsiderations(user, "999").page == 2
  end

  test "admins add, replace and remove groups without changing memberships or page content", %{
    admin: admin,
    user: user,
    owned: owned,
    other: other
  } do
    {:ok, first} = Groups.create_group(admin, %{name: "First", slug: "first"})
    {:ok, second} = Groups.create_group(admin, %{name: "Second", slug: "second"})
    {:ok, _} = Groups.join_group(user, first)
    assert {:ok, linked} = Reconsiderations.update_group(admin, owned.id, first.id)
    assert linked.group_id == first.id

    assert {:ok, linked} =
             Reconsiderations.update_group(admin, to_string(owned.id), to_string(second.id))

    assert linked.group_id == second.id
    assert linked.title == owned.title
    assert linked.creator_id == owned.creator_id
    assert {:ok, removed} = Reconsiderations.update_group(admin, owned.id, "")
    assert is_nil(removed.group_id)
    assert {:ok, _} = Reconsiderations.update_group(admin, owned.id, nil)
    assert {:ok, linked_draft} = Reconsiderations.update_group(admin, other.id, first.id)
    refute linked_draft.published
    assert Groups.member?(user, first)
    refute Groups.member?(user, second)
  end

  test "group management rejects nonadmins, missing pages and invalid group IDs", %{
    admin: admin,
    user: user,
    owned: owned
  } do
    for actor <- [user, nil] do
      assert {:error, :forbidden} = Reconsiderations.update_group(actor, owned.id, nil)
    end

    for id <- ["bad", -1, nil] do
      assert {:error, :not_found} = Reconsiderations.update_group(admin, id, nil)
    end

    for id <- ["bad", -1] do
      assert {:error, changeset} = Reconsiderations.update_group(admin, owned.id, id)
      assert errors_on(changeset).group_id
    end

    assert is_nil(Repo.get!(Reconsideration, owned.id).group_id)
  end
end
