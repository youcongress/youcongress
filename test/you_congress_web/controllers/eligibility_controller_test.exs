defmodule YouCongressWeb.EligibilityControllerTest do
  use YouCongressWeb.ConnCase, async: true

  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures

  alias YouCongress.{Accounts, PendingActions, Repo, Votes}

  test "requires login", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/account/age")) == "/log_in"
  end

  test "unconfirmed adults are gated but can access policy and their data", %{conn: conn} do
    user = user_fixture(%{adult_confirmed_at: nil})
    conn = log_in_user(conn, user)
    assert redirected_to(get(conn, ~p"/council")) == "/account/age"
    assert html_response(get(conn, ~p"/account/age"), 200) =~ "I am 18 or over."
    assert html_response(get(conn, ~p"/privacy-policy"), 200) =~ "Privacy Policy"

    assert json_response(get(conn, ~p"/settings/account-data.json"), 200)["account"]["id"] ==
             user.id
  end

  test "a missing or negative declaration does not record acceptance", %{conn: conn} do
    user = user_fixture(%{adult_confirmed_at: nil})
    conn = conn |> log_in_user(user) |> post(~p"/account/age", %{"adult" => "false"})
    assert html_response(conn, 422) =~ "Please confirm"
    refute Accounts.adult_confirmed?(Repo.reload!(user))
  end

  test "age confirmation hides optional phone and newsletter prompts, including errors", %{
    conn: conn
  } do
    for phone_confirmed? <- [false, true] do
      user = user_fixture(%{adult_confirmed_at: nil, voting_consented_at: nil}, nil, false)
      {:ok, user} = Accounts.confirm_user_email(user)
      user = if phone_confirmed?, do: elem(Accounts.confirm_user_phone(user), 1), else: user

      assert Accounts.account_completion_prompt(user) ==
               if(phone_confirmed?, do: :newsletter, else: :phone)

      conn = log_in_user(conn, user)

      for html <- [
            conn |> get(~p"/account/age") |> html_response(200),
            conn |> post(~p"/account/age", %{"adult" => "false"}) |> html_response(422)
          ] do
        assert html =~ "adult-confirmation"
        refute html =~ "account-completion-banner"
        refute html =~ "Verify your phone"
        refute html =~ "Get YouCongress updates"
      end
    end
  end

  test "acceptance belongs only to the authenticated user and is idempotent", %{conn: conn} do
    user = user_fixture(%{adult_confirmed_at: nil})
    other = user_fixture(%{adult_confirmed_at: nil})
    conn = log_in_user(conn, user)

    response = post(conn, ~p"/account/age", %{"adult" => "true", "user_id" => other.id})
    assert redirected_to(response) == "/"
    assert Accounts.adult_confirmed?(Repo.reload!(user))
    refute Accounts.adult_confirmed?(Repo.reload!(other))

    confirmed_at = Repo.reload!(user).adult_confirmed_at
    post(conn, ~p"/account/age", %{"adult" => "true"})
    assert Repo.reload!(user).adult_confirmed_at == confirmed_at
  end

  test "pending actions wait for age confirmation even with a confirmed email", %{conn: conn} do
    user = user_fixture(%{adult_confirmed_at: nil})
    statement = statement_fixture()

    payload = %{
      "delegate_ids" => [],
      "votes" => %{
        "one" => %{"statement_id" => statement.id, "answer" => "for"}
      }
    }

    assert :ok = PendingActions.process(user, payload)
    refute Votes.get_by(author_id: user.author_id, statement_id: statement.id)

    conn |> log_in_user(user) |> post(~p"/account/age", %{"adult" => "true"})
    assert Votes.get_by(author_id: user.author_id, statement_id: statement.id)
  end

  test "an API key cannot bypass adult confirmation" do
    user = user_fixture(%{adult_confirmed_at: nil})
    {:ok, %{token: token}} = Accounts.create_api_key_for_user(user, %{"name" => "test"})
    assert {:error, :invalid_api_key} = Accounts.get_user_by_api_key(token)
    {:ok, _} = Accounts.confirm_adult_eligibility(user, true)
    assert {:ok, %{id: id}} = Accounts.get_user_by_api_key(token)
    assert id == user.id
  end

  test "LiveView connections cannot bypass the browser age gate" do
    user = user_fixture(%{adult_confirmed_at: nil})
    token = Accounts.generate_user_session_token(user)
    socket = %Phoenix.LiveView.Socket{view: YouCongressWeb.TrustLive.Council}

    assert {:halt, socket} =
             YouCongressWeb.UserAuth.on_mount(
               :refresh_current_user,
               %{},
               %{"user_token" => token},
               socket
             )

    assert {:redirect, %{to: "/account/age"}} = socket.redirected
  end
end
