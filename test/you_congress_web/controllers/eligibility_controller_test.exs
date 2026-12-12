defmodule YouCongressWeb.EligibilityControllerTest do
  use YouCongressWeb.ConnCase, async: true

  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures

  alias YouCongress.{Accounts, PendingActions, Repo, Votes}
  alias YouCongress.Privacy.{VotingConsent, VotingConsentReceipt}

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

  test "email signup keeps age forms valid across concurrent page loads", %{conn: conn} do
    user = user_fixture(%{adult_confirmed_at: nil, voting_consented_at: nil}, nil, false)

    token =
      extract_user_token(fn url ->
        Accounts.deliver_user_registration_magic_link_instructions(user, url)
      end)

    login_page =
      conn
      |> put_private(:plug_skip_csrf_protection, false)
      |> get(~p"/log_in/magic-link/#{token}")

    [login_csrf] =
      login_page.resp_body
      |> Floki.parse_document!()
      |> Floki.attribute("#magic_link_confirmation_form input[name=_csrf_token]", "value")

    signed_in =
      login_page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post(~p"/log_in/magic-link/#{token}", %{
        "_csrf_token" => login_csrf,
        "return_to" => "/account/voting"
      })

    assert redirected_to(signed_in) == "/account/voting"
    assert Accounts.get_user!(user.id).email_confirmed_at
    assert is_binary(get_session(signed_in, :_csrf_token))
    refute get_session(signed_in, :_csrf_token) == get_session(login_page, :_csrf_token)

    # Both requests start with the same post-login cookie, as tabs/frames can.
    first_page =
      signed_in
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> get(~p"/account/age")

    second_page =
      signed_in
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> get(~p"/account/age")

    [age_csrf] =
      first_page.resp_body
      |> Floki.parse_document!()
      |> Floki.attribute("#adult-confirmation input[name=_csrf_token]", "value")

    for invalid_token <- [nil, login_csrf, "invalid"] do
      assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
        second_page
        |> recycle()
        |> put_private(:plug_skip_csrf_protection, false)
        |> post(~p"/account/age", %{"_csrf_token" => invalid_token, "adult" => "true"})
      end
    end

    refute Accounts.adult_confirmed?(Repo.reload!(user))

    response =
      second_page
      |> recycle()
      |> put_private(:plug_skip_csrf_protection, false)
      |> post(~p"/account/age", %{"_csrf_token" => age_csrf, "adult" => "true"})

    assert redirected_to(response) == "/"
    assert Accounts.adult_confirmed?(Repo.reload!(user))
  end

  test "development mailbox requests do not replace the signup return path", %{conn: conn} do
    user = user_fixture(%{adult_confirmed_at: nil})

    for path <- ["/dev/mailbox", "/dev/mailbox/message-id", "/dev/mailbox/message-id/html"] do
      conn =
        conn
        |> init_test_session(%{age_return_to: "/account/voting?return_to=/reconsider"})
        |> assign(:current_user, user)
        |> Map.put(:request_path, path)
        |> YouCongressWeb.UserAuth.require_adult_confirmation([])

      refute conn.halted
      assert get_session(conn, :age_return_to) == "/account/voting?return_to=/reconsider"
    end
  end

  test "a missing or negative declaration does not record acceptance", %{conn: conn} do
    user = user_fixture(%{adult_confirmed_at: nil})
    conn = conn |> log_in_user(user) |> post(~p"/account/age", %{"adult" => "false"})
    assert html_response(conn, 422) =~ "Please confirm"
    refute Accounts.adult_confirmed?(Repo.reload!(user))
  end

  test "age confirmation and optional voting return to the original page in one step", %{
    conn: conn
  } do
    for enable_voting? <- [false, true] do
      user = user_fixture(%{adult_confirmed_at: nil, voting_consented_at: nil})
      path = "/account/voting?" <> URI.encode_query(%{return_to: "/reconsider?from=signup"})
      conn = conn |> log_in_user(user) |> get(path)
      assert redirected_to(conn) == "/account/age"
      page = conn |> recycle() |> get("/account/age")
      form = page |> html_response(200) |> Floki.parse_document!()
      assert [_] = Floki.find(form, "#adult-confirmation input[name=adult][required]")

      assert [_] =
               Floki.find(
                 form,
                 "#adult-confirmation input[name=consent]:not([required]):not([checked])"
               )

      params = %{"adult" => "true", "version" => VotingConsent.version()}
      params = if enable_voting?, do: Map.put(params, "consent", "true"), else: params

      result = page |> recycle() |> post("/account/age", params)
      assert redirected_to(result) == "/reconsider?from=signup"
      user = Repo.reload!(user)
      assert Accounts.adult_confirmed?(user)
      assert VotingConsent.accepted?(user) == enable_voting?

      assert !!Repo.get_by(VotingConsentReceipt, user_id: user.id, action: "accepted") ==
               enable_voting?
    end
  end

  test "voting requires both an adult declaration and the displayed consent version", %{
    conn: conn
  } do
    user = user_fixture(%{adult_confirmed_at: nil, voting_consented_at: nil})
    conn = log_in_user(conn, user)

    for params <- [
          %{consent: "true", version: VotingConsent.version()},
          %{adult: "true", consent: "true", version: "stale"}
        ] do
      assert conn |> post("/account/age", params) |> html_response(422) =~ "Please"
      refute Accounts.adult_confirmed?(Repo.reload!(user))
      refute VotingConsent.accepted?(Repo.reload!(user))
    end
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
