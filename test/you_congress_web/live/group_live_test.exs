defmodule YouCongressWeb.GroupLiveTest do
  use YouCongressWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  alias YouCongress.Groups
  alias YouCongress.Reconsiderations

  setup do
    admin =
      admin_fixture(%{}, %{
        name: "Admin",
        username: "groupadmin#{System.unique_integer([:positive])}"
      })

    {:ok, group} = Groups.create_group(admin, %{name: "iaS", slug: "ias"})
    %{admin: admin, group: group}
  end

  test "admins create groups while other users cannot access the form", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _} = live(log_in_user(conn, admin), "/groups/new")
    view |> form("#group-form", group: %{name: "New group", slug: "new-group"}) |> render_submit()
    assert_redirect(view, "/groups/new-group")
    assert Groups.get_group_by_slug!("new-group").name == "New group"

    assert {:error, {:redirect, _}} =
             live(log_in_user(build_conn(), user_fixture()), "/groups/new")

    assert {:error, {:redirect, _}} = live(build_conn(), "/groups/new")
  end

  test "invalid creation shows a validation error", %{conn: conn, admin: admin} do
    {:ok, view, _} = live(log_in_user(conn, admin), "/groups/new")
    view |> form("#group-form", group: %{name: "Duplicate", slug: "ias"}) |> render_submit()
    assert render(view) =~ "has already been taken"
  end

  test "guests see auth return links and cannot forge membership events", %{
    conn: conn,
    group: group
  } do
    {:ok, view, _} = live(conn, "/groups/ias")
    assert has_element?(view, "h1", "iaS")
    assert has_element?(view, "a[href='/log_in?return_to=%2Fgroups%2Fias']")
    assert has_element?(view, "a[href='/sign_up?return_to=%2Fgroups%2Fias']")
    refute has_element?(view, "#group-membership button")
    view |> with_target("#group-membership") |> render_click("join", %{})
    assert has_element?(view, "[role=alert]", "Could not join")
    view |> with_target("#group-membership") |> render_click("leave", %{})
    assert has_element?(view, "[role=alert]", "Could not leave")
    assert Groups.list_groups() == [group]
    assert YouCongress.Repo.aggregate(YouCongress.Groups.Membership, :count) == 0
  end

  test "users can join, reload and leave from a public group page", %{conn: conn, group: group} do
    user = user_fixture()
    conn = log_in_user(conn, user)
    {:ok, view, _} = live(conn, "/groups/ias")
    view |> element("#group-membership button", "Join group") |> render_click()
    assert Groups.member?(user, group)
    {:ok, view, _} = live(conn, "/groups/ias")
    view |> element("#group-membership button", "Leave group") |> render_click()
    refute Groups.member?(user, group)
    assert has_element?(view, "#group-membership button", "Join group")
  end

  test "unknown groups return not found", %{conn: conn} do
    assert_raise Ecto.NoResultsError, fn -> live(conn, "/groups/missing") end
  end

  test "only admins see the reconsider group selector", %{conn: conn, admin: admin} do
    {:ok, view, _} = live(log_in_user(conn, admin), "/reconsider/new")
    assert has_element?(view, "select[name='reconsideration[group_id]'] option", "iaS")
    user = user_fixture(%{}, %{name: "Creator", username: "groupcreator"})
    {:ok, view, _} = live(log_in_user(build_conn(), user), "/reconsider/new")
    refute has_element?(view, "select[name='reconsideration[group_id]']")
  end

  test "results invite participants but not previewers, and membership survives removing a vote",
       %{conn: conn, admin: admin, group: group} do
    statement = statement_fixture()

    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        admin,
        %{
          "title" => "Group reconsider",
          "content_url" => "https://example.com/article",
          "content_type" => "article",
          "group_id" => group.id
        },
        [statement.id],
        []
      )

    path = "/@#{reconsideration.creator.username}/r/#{reconsideration.slug}"
    {:ok, preview, _} = live(log_in_user(conn, admin), path <> "?results=true")
    refute has_element?(preview, "#reconsider-group-membership")
    refute has_element?(preview, "#reconsider-comment-forms")
    assert has_element?(preview, "#reconsider-public-opinions")
    user = user_fixture()
    conn = log_in_user(build_conn(), user)
    {:ok, view, _} = live(conn, path)
    refute has_element?(view, "#reconsider-group-membership")

    render_submit(view, "submit", %{
      "response" => %{
        "answers" => %{to_string(statement.id) => %{"before" => "against", "after" => "for"}},
        "delegate_ids" => []
      }
    })

    assert has_element?(
             view,
             "#reconsider-group-membership + #reconsider-opinions #reconsider-comment-forms"
           )

    assert has_element?(view, "#reconsider-comment-forms + #reconsider-public-opinions")
    view |> element("#reconsider-group-membership button", "Join group") |> render_click()
    assert Groups.member?(user, group)
    {:ok, view, _} = live(conn, path)
    view |> element("#reconsider-group-membership button", "Leave group") |> render_click()
    refute Groups.member?(user, group)
    assert Reconsiderations.participated?(reconsideration.id, user.author_id)
    view |> element("#reconsider-group-membership button", "Join group") |> render_click()
    render_click(view, "remove-response")
    refute has_element?(view, "#reconsider-group-membership")
    assert Groups.member?(user, group)
  end
end
