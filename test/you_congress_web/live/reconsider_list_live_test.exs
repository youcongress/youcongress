defmodule YouCongressWeb.ReconsiderListLiveTest do
  use YouCongressWeb.ConnCase, async: true
  import Phoenix.LiveViewTest
  import YouCongress.AccountsFixtures
  import YouCongress.ReconsiderationsFixtures
  alias YouCongress.Groups
  alias YouCongress.Reconsiderations

  setup do
    user = user_fixture(%{}, %{name: "Page creator", username: "listcreator"})
    admin = admin_fixture(%{}, %{name: "Page admin", username: "listadmin"})
    owned = reconsideration_fixture(user, %{title: "My article"})

    other =
      reconsideration_fixture(admin, %{title: "Another article", hide_creator_attribution: true})

    %{user: user, admin: admin, owned: owned, other: other}
  end

  test "guests authenticate and the landing page links to the list", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/log_in"}}} = live(conn, "/reconsider/list")
    {:ok, view, _} = live(conn, "/reconsider")
    assert has_element?(view, "#reconsider-list-link[href='/reconsider/list']")
  end

  test "users see created pages and read-only groups, excluding pages they voted on", %{
    conn: conn,
    user: user,
    admin: admin,
    owned: owned,
    other: other
  } do
    {:ok, group} = Groups.create_group(admin, %{name: "iaS", slug: "ias"})
    {:ok, _} = Reconsiderations.update_group(admin, owned.id, group.id)
    vote(other, user)

    {:ok, view, _} =
      live(log_in_user(conn, user), "/reconsider/list?creator_id=#{admin.author_id}")

    assert has_element?(view, "h1", "My reconsider pages")

    assert has_element?(
             view,
             "#reconsideration-#{owned.id} a[href='/@listcreator/r/#{owned.slug}']"
           )

    assert has_element?(view, "#reconsideration-#{owned.id} a[href='/groups/ias']")
    refute has_element?(view, "#reconsideration-#{other.id}")
    refute has_element?(view, "form[id^=group-link]")

    render_submit(view, "save-group", %{
      "reconsideration_id" => to_string(owned.id),
      "group_link" => %{"group_id" => ""}
    })

    assert Reconsiderations.get_reconsideration!(owned.id).group_id == group.id
  end

  test "admins see all pages and hidden creator attribution; unpublished pages have no public link",
       %{conn: conn, user: user, admin: admin, owned: owned, other: other} do
    unpublished = reconsideration_fixture(user, %{published: false})
    {:ok, view, _} = live(log_in_user(conn, admin), "/reconsider/list")
    assert has_element?(view, "h1", "All reconsider pages")

    for id <- [owned.id, other.id, unpublished.id] do
      assert has_element?(view, "#reconsideration-#{id}")
      assert has_element?(view, "#group-link-#{id}")
    end

    assert has_element?(view, "#reconsideration-#{other.id}", "Created by Page admin")
    assert has_element?(view, "#reconsideration-#{unpublished.id}", "Unpublished")
    refute has_element?(view, "#reconsideration-#{unpublished.id} h2 a")
  end

  test "admin add, change and remove updates results on reload and preserves memberships", %{
    conn: conn,
    user: user,
    admin: admin,
    owned: owned
  } do
    {:ok, first} = Groups.create_group(admin, %{name: "First", slug: "first"})
    {:ok, second} = Groups.create_group(admin, %{name: "Second", slug: "second"})
    {:ok, _} = Groups.join_group(user, first)
    vote(owned, user)
    admin_conn = log_in_user(conn, admin)
    user_conn = log_in_user(build_conn(), user)
    {:ok, view, _} = live(admin_conn, "/reconsider/list")

    for group <- [first, second] do
      view
      |> form("#group-link-#{owned.id}", group_link: %{group_id: to_string(group.id)})
      |> render_submit()

      assert has_element?(view, "#reconsideration-#{owned.id} a[href='/groups/#{group.slug}']")
      {:ok, results, _} = live(user_conn, "/@listcreator/r/#{owned.slug}")
      assert has_element?(results, "#reconsider-group-membership a[href='/groups/#{group.slug}']")
    end

    view |> form("#group-link-#{owned.id}", group_link: %{group_id: ""}) |> render_submit()
    assert has_element?(view, "#reconsideration-#{owned.id}", "No group")
    {:ok, results, _} = live(user_conn, "/@listcreator/r/#{owned.slug}")
    refute has_element?(results, "#reconsider-group-membership")
    assert Groups.member?(user, first)
    refute Groups.member?(user, second)
    assert Reconsiderations.participated?(owned.id, user.author_id)
  end

  test "failed group updates show an error without changing the saved group", %{
    conn: conn,
    admin: admin,
    owned: owned
  } do
    {:ok, view, _} = live(log_in_user(conn, admin), "/reconsider/list")

    render_submit(view, "save-group", %{
      "reconsideration_id" => to_string(owned.id),
      "group_link" => %{"group_id" => "-1"}
    })

    assert has_element?(
             view,
             "#reconsideration-#{owned.id} [role=alert]",
             "Choose an existing group"
           )

    assert is_nil(Reconsiderations.get_reconsideration!(owned.id).group_id)

    render_submit(view, "save-group", %{
      "reconsideration_id" => "-1",
      "group_link" => %{"group_id" => ""}
    })

    assert render(view) =~ "could not be found"
  end

  test "empty states and pagination are usable", %{conn: conn, user: user, owned: owned} do
    {:ok, empty, _} = live(log_in_user(conn, user_fixture()), "/reconsider/list")
    assert has_element?(empty, "#reconsider-list-empty")
    refute has_element?(empty, "nav[aria-label='Reconsider pages']")

    for n <- 1..25 do
      reconsideration_fixture(user, %{title: "Page #{n}"})
    end

    {:ok, view, _} = live(log_in_user(conn, user), "/reconsider/list")
    assert has_element?(view, "nav", "Page 1 of 2")
    view |> element("a", "Next") |> render_click()
    assert_patch(view, "/reconsider/list?page=2")
    assert has_element?(view, "#reconsideration-#{owned.id}")
    refute has_element?(view, "a", "Next")
    view |> element("a", "Previous") |> render_click()
    assert_patch(view, "/reconsider/list?page=1")
  end

  defp vote(reconsideration, user) do
    statement_id = hd(reconsideration.reconsideration_statements).statement_id

    {:ok, _} =
      Reconsiderations.submit_response(
        reconsideration,
        user,
        %{to_string(statement_id) => %{"before" => "for", "after" => "for"}},
        []
      )
  end
end
