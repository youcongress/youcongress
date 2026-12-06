defmodule YouCongress.GroupsTest do
  use YouCongress.DataCase, async: true
  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  alias YouCongress.Groups
  alias YouCongress.Groups.{Group, Membership}
  alias YouCongress.Reconsiderations

  setup do
    admin = admin_fixture()
    {:ok, group} = Groups.create_group(admin, %{name: " iaS ", slug: " IAS "})
    %{admin: admin, group: group, user: user_fixture()}
  end

  test "only admins create groups and names retain their case", %{group: group, user: user} do
    assert group.name == "iaS"
    assert group.slug == "ias"
    assert Groups.get_group_by_slug!("ias").id == group.id
    assert Groups.list_groups() == [group]
    assert {:error, :forbidden} = Groups.create_group(user, %{name: "Other", slug: "other"})
    assert {:error, :forbidden} = Groups.create_group(nil, %{})
  end

  test "validates names and unique, reserved, and malformed slugs", %{admin: admin} do
    for slug <- ["IAS", "new", "bad slug", "two--hyphens", "-start", "end-", ""] do
      assert {:error, changeset} = Groups.create_group(admin, %{name: "Group", slug: slug})
      assert errors_on(changeset).slug
    end

    assert {:error, changeset} = Groups.create_group(admin, %{name: "  ", slug: "valid"})
    assert errors_on(changeset).name
  end

  test "joining and leaving is idempotent and scoped to the user", %{
    group: group,
    user: user,
    admin: admin
  } do
    refute Groups.member?(user, group)
    assert {:ok, _} = Groups.join_group(user, group)
    assert {:ok, _} = Groups.join_group(user, group)
    assert {:ok, _} = Groups.join_group(admin, group)
    assert Repo.aggregate(Membership, :count) == 2
    assert Groups.member?(user, group)
    assert :ok = Groups.leave_group(user, group)
    assert :ok = Groups.leave_group(user, group)
    refute Groups.member?(user, group)
    assert Groups.member?(admin, group)
    assert {:error, :forbidden} = Groups.join_group(nil, group)
    assert {:error, :forbidden} = Groups.leave_group(nil, group)
    refute Groups.member?(nil, group)
  end

  test "deleting a group cleans up memberships", %{group: group, user: user} do
    {:ok, _} = Groups.join_group(user, group)
    Repo.delete!(group)
    assert Repo.aggregate(Membership, :count) == 0
    assert {:error, _} = Groups.join_group(user, group)
  end

  test "only admins link existing groups when creating reconsiderations", %{
    admin: admin,
    user: user,
    group: group
  } do
    statement = statement_fixture()

    attrs = %{
      "title" => "Group article",
      "content_url" => "https://example.com/article",
      "content_type" => "article",
      "group_id" => group.id
    }

    assert {:error, "Only admins can link a group."} =
             Reconsiderations.create_reconsideration(user, attrs, [statement.id], [])

    assert {:ok, reconsideration} =
             Reconsiderations.create_reconsideration(admin, attrs, [statement.id], [])

    assert reconsideration.group.id == group.id

    assert {:error, changeset} =
             Reconsiderations.create_reconsideration(
               admin,
               Map.put(attrs, "group_id", -1),
               [statement.id],
               []
             )

    assert errors_on(changeset).group_id

    assert {:ok, unlinked} =
             Reconsiderations.create_reconsideration(
               user,
               Map.delete(attrs, "group_id"),
               [statement.id],
               []
             )

    assert is_nil(unlinked.group)
    Repo.delete!(Repo.get!(Group, group.id))
    assert is_nil(Reconsiderations.get_reconsideration!(reconsideration.id).group)
  end
end
