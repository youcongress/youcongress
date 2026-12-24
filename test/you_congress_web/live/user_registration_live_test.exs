defmodule YouCongressWeb.UserRegistrationLiveTest do
  use YouCongressWeb.ConnCase

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions
  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures

  alias YouCongress.Accounts
  alias YouCongress.Accounts.UserToken
  alias YouCongress.PendingActions.PendingRegistrationAction
  alias YouCongress.Repo
  alias YouCongress.Votes

  describe "Registration page" do
    test "renders registration page", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/sign_up")

      assert html =~ "Register for an account"
      assert html =~ "Log in"
      assert html =~ "Email me a code"
      refute html =~ ~s(type="password")
    end

    test "creates a passwordless account and signs in only after email verification", %{
      conn: conn
    } do
      email = unique_user_email()
      {:ok, lv, _html} = live(conn, ~p"/sign_up?return_to=/settings")

      html =
        lv
        |> form("#registration_form", user: %{name: "New User", email: email})
        |> render_submit()

      assert html =~ "Enter your confirmation code"
      assert html =~ "within 10 minutes"

      user = Accounts.get_user_by_email(email)
      assert user
      assert user.hashed_password == nil
      assert user.email_confirmed_at == nil
      refute Repo.get_by(UserToken, user_id: user.id, context: "magic_login")

      assert_email_sent(fn email_message ->
        assert email_message.to == [{"", "hector@youcongress.org"}]
        assert email_message.subject == "New YouCongress signup"
        assert email_message.text_body =~ "Name: New User"

        assert email_message.text_body =~
                 "Profile: #{YouCongressWeb.Endpoint.url()}/a/#{user.author_id}"

        refute email_message.text_body =~ email
        true
      end)

      code = signup_code(email)
      token = verify_signup_code(lv, code)
      assert has_element?(lv, "#signup-sign-in input[name=return_to][value='/settings']")
      assert {:ok, confirmed} = Accounts.consume_magic_login_token(token)
      assert confirmed.id == user.id
      assert confirmed.email_confirmed_at
      assert :error = Accounts.consume_magic_login_token(token)
    end

    test "resend replaces the code and preserves the Reconsider destination", %{conn: conn} do
      email = unique_user_email()
      return_to = "/@jejej/r/could-ai-lead-to-human-extinction"
      {:ok, lv, _html} = live(conn, ~p"/sign_up?#{%{return_to: return_to}}")

      lv
      |> form("#registration_form", user: %{name: "Reconsider participant", email: email})
      |> render_submit()

      first = signup_code(email)
      render_click(lv, "resend_email")
      second = signup_code(email)
      invalid = if first == second, do: wrong_code(second), else: first
      assert submit_code(lv, invalid) =~ "Incorrect code"
      refute has_element?(lv, "#signup-sign-in")
      verify_signup_code(lv, second)
      assert has_element?(lv, "#signup-sign-in input[name=return_to][value='#{return_to}']")
    end

    test "too many wrong codes invalidate the challenge", %{conn: conn} do
      email = unique_user_email()
      {:ok, lv, _} = live(conn, ~p"/sign_up")
      lv |> form("#registration_form", user: %{name: "New User", email: email}) |> render_submit()
      code = signup_code(email)

      for _ <- 1..5, do: submit_code(lv, wrong_code(code))
      assert has_element?(lv, "[role=alert]", "Too many attempts.")
      submit_code(lv, code)
      refute has_element?(lv, "#signup-sign-in")
      refute Accounts.get_user_by_email(email).email_confirmed_at
      render_click(lv, "change-email")
      assert has_element?(lv, "#registration_form")
    end

    test "an expired sign-in code is rejected even when correct" do
      email = unique_user_email()
      {:ok, challenge} = Accounts.SignInCode.deliver(email)
      expired = %{challenge | expires: System.monotonic_time(:second) - 1}
      assert :expired = Accounts.SignInCode.verify(expired, signup_code(email))
    end

    test "an existing email receives the same registration response without disclosure", %{
      conn: conn
    } do
      existing_user = user_fixture()
      {:ok, lv, _html} = live(conn, ~p"/sign_up")

      html =
        lv
        |> form("#registration_form",
          user: %{name: "Different Name", email: existing_user.email}
        )
        |> render_submit()

      assert html =~ "Enter your confirmation code"
      refute html =~ "has already been taken"
      refute Repo.get_by(UserToken, user_id: existing_user.id, context: "magic_login")

      code = signup_code(existing_user.email)
      assert submit_code(lv, wrong_code(code)) =~ "Incorrect code"
      refute has_element?(lv, "#signup-sign-in")
      token = verify_signup_code(lv, code)
      assert {:ok, confirmed} = Accounts.consume_magic_login_token(token)
      assert confirmed.id == existing_user.id
      refute Accounts.get_user!(confirmed.id, include: [:author]).author.name == "Different Name"
    end

    test "does not carry pre-consent votes through registration", %{
      conn: conn
    } do
      email = unique_user_email()
      statement = statement_fixture()

      pending_actions =
        Jason.encode!(%{
          delegate_ids: [],
          votes: %{
            statement.id => %{statement_id: statement.id, answer: "for"}
          }
        })

      {:ok, lv, _html} = live(conn, ~p"/sign_up?pending_actions=#{pending_actions}")

      lv
      |> form("#registration_form", user: %{name: "Pending Voter", email: email})
      |> render_submit()

      user = Accounts.get_user_by_email(email)
      refute user.email_confirmed_at
      refute Votes.get_by(%{author_id: user.author_id, statement_id: statement.id})
      assert Repo.get_by(PendingRegistrationAction, user_id: user.id).payload["votes"] == %{}

      token = verify_signup_code(lv, signup_code(email))

      assert {:ok, confirmed_user} = Accounts.consume_magic_login_token(token)
      assert confirmed_user.email_confirmed_at
      refute Votes.get_by(%{author_id: user.author_id, statement_id: statement.id})

      {:ok, confirmed_user} = Accounts.confirm_adult_eligibility(confirmed_user, true)
      assert :ok = YouCongress.PendingActions.process_staged(confirmed_user)
      refute Votes.get_by(%{author_id: user.author_id, statement_id: statement.id})
      refute YouCongress.Privacy.VotingConsent.accepted?(confirmed_user)
      refute Repo.get_by(PendingRegistrationAction, user_id: user.id)
    end

    test "discards pre-consent Reconsider responses and staged people during signup", %{
      conn: conn
    } do
      email = unique_user_email()

      pending_actions =
        Jason.encode!(%{
          delegate_ids: [],
          votes: %{},
          reconsideration: %{
            slug: "pending-reconsideration",
            responses: %{},
            delegate_ids: [],
            new_people: [%{name: "Pending expert", bio: "Added before registration."}]
          }
        })

      {:ok, lv, _html} = live(conn, ~p"/sign_up?pending_actions=#{pending_actions}")

      lv
      |> form("#registration_form", user: %{name: "Pending participant", email: email})
      |> render_submit()

      user = Accounts.get_user_by_email(email)
      pending = Repo.get_by(PendingRegistrationAction, user_id: user.id)

      refute Map.has_key?(pending.payload, "reconsideration")
      assert pending.payload["votes"] == %{}
    end

    test "preserves return_to in OAuth links", %{conn: conn} do
      {:ok, _lv, html} = live(conn, ~p"/sign_up?return_to=/p/test-statement")

      assert html =~ ~s(href="/auth/google?return_to=%2Fp%2Ftest-statement")
    end

    test "a user with a confirmed email returns directly to what they were doing", %{conn: conn} do
      user = user_fixture(%{}, %{name: "New user", twin_origin: false}, false)
      {:ok, user} = Accounts.confirm_user_email(user)
      conn = log_in_user(conn, user)

      assert {:error, {:redirect, %{to: "/p/test-statement"}}} =
               live(conn, ~p"/sign_up?return_to=/p/test-statement")
    end

    test "phone verification remains available when explicitly requested", %{conn: conn} do
      user = user_fixture(%{}, %{name: "New user", twin_origin: false}, false)
      {:ok, user} = Accounts.confirm_user_email(user)
      conn = log_in_user(conn, user)

      {:ok, lv, html} = live(conn, ~p"/sign_up?phone=true&return_to=/settings")

      assert html =~ "Enter your mobile phone number"
      assert html =~ "Maybe later"

      render_click(lv, "skip_phone")
      assert Accounts.get_user!(user.id).phone_verification_prompt_dismissed_at
    end

    test "email-code attempts remain limited across LiveView remounts", %{conn: conn} do
      user = user_fixture(%{}, %{name: "Unconfirmed user"}, false)

      {:ok, email} =
        Accounts.deliver_user_confirmation_instructions(
          user,
          &"https://example.com/users/confirm/#{&1}"
        )

      [_, valid_code] =
        Regex.run(~r/confirmation code is: (\d{6})/, email.text_body)

      invalid_code = if valid_code == "000000", do: "111111", else: "000000"

      conn = log_in_user(conn, user)

      for _ <- 1..5 do
        {:ok, lv, html} = live(conn, ~p"/sign_up")
        assert html =~ "Enter your confirmation code"

        lv
        |> form("#email_verification_form", user: %{email_verification_code: invalid_code})
        |> render_submit()
      end

      {:ok, lv, _html} = live(conn, ~p"/sign_up")

      html =
        lv
        |> form("#email_verification_form", user: %{email_verification_code: valid_code})
        |> render_submit()

      assert html =~ "Enter your confirmation code"
      refute Accounts.get_user!(user.id).email_confirmed_at
    end
  end

  defp signup_code(email) do
    assert_received {:email,
                     %{to: [{"", ^email}], subject: "Your YouCongress sign-in code"} = message}

    refute message.text_body =~ "/log_in/magic-link/"
    refute message.html_body =~ "/log_in/magic-link/"
    [code] = Regex.run(~r/\b[0-9]{6}\b/, message.text_body)
    assert message.html_body =~ code
    code
  end

  defp wrong_code("000000"), do: "111111"
  defp wrong_code(_), do: "000000"

  defp submit_code(view, code) do
    view
    |> form("#email_verification_form", user: %{email_verification_code: code})
    |> render_submit()
  end

  defp verify_signup_code(view, code) do
    submit_code(view, code)
    html = view |> element("#signup-sign-in") |> render()

    ["/log_in/magic-link/" <> token] =
      html |> Floki.parse_fragment!() |> Floki.attribute("action")

    token
  end
end
