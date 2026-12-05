defmodule YouCongressWeb.VotingConsentControllerTest do
  use YouCongressWeb.ConnCase, async: false
  import Phoenix.LiveViewTest
  import YouCongress.AccountsFixtures
  import YouCongress.StatementsFixtures
  alias YouCongress.{Accounts, Repo, Votes}
  alias YouCongress.Privacy.VotingConsent

  test "requires authentication, but signup and browsing do not require consent", %{conn: conn} do
    assert redirected_to(get(conn, ~p"/account/voting")) == "/log_in"
    assert html_response(get(conn, ~p"/sign_up"), 200) =~ "Sign up"
    user = user_fixture(%{voting_consented_at: nil})
    assert html_response(conn |> log_in_user(user) |> get(~p"/explore"), 200) =~ "YouCongress"
  end

  test "voting consent pages hide both optional account prompts, including errors", %{conn: conn} do
    for phone_confirmed? <- [false, true] do
      user = user_fixture(%{voting_consented_at: nil}, nil, false)
      {:ok, user} = Accounts.confirm_user_email(user)
      user = if phone_confirmed?, do: elem(Accounts.confirm_user_phone(user), 1), else: user
      conn = log_in_user(conn, user)
      prompt = if phone_confirmed?, do: "Get YouCongress updates", else: "Verify your phone"
      assert conn |> get(~p"/about") |> html_response(200) =~ prompt

      for html <- [
            conn |> get(~p"/account/voting") |> html_response(200),
            conn |> post(~p"/account/voting", %{}) |> html_response(422)
          ] do
        assert html =~ "voting-consent-checkbox"
        refute html =~ "account-completion-banner"
        refute html =~ "Verify your phone"
        refute html =~ "Get YouCongress updates"
      end
    end
  end

  test "the voting dialog hides the optional prompt and restores it when dismissed", %{conn: conn} do
    statement = statement_fixture()

    for phone_confirmed? <- [false, true] do
      user = user_fixture(%{voting_consented_at: nil}, nil, false)
      {:ok, user} = Accounts.confirm_user_email(user)
      user = if phone_confirmed?, do: elem(Accounts.confirm_user_phone(user), 1), else: user
      conn = log_in_user(conn, user)
      prompt = if phone_confirmed?, do: "Get YouCongress updates", else: "Verify your phone"
      {:ok, view, _} = live(conn, ~p"/p/#{statement.slug}")

      assert has_element?(view, "#account-completion-banner", prompt)
      view |> element("#cast-vote-for") |> render_click()
      assert has_element?(view, "#voting-consent-modal")
      refute has_element?(view, "#account-completion-banner")
      render_click(view, "close-voting-consent")
      refute has_element?(view, "#voting-consent-modal")
      assert has_element?(view, "#account-completion-banner", prompt)
    end
  end

  test "missing or false checkbox is rejected and consent belongs only to the session user", %{
    conn: conn
  } do
    user = user_fixture(%{voting_consented_at: nil})
    other = user_fixture(%{voting_consented_at: nil})
    conn = log_in_user(conn, user)

    for choice <- [nil, "false"] do
      assert html_response(
               post(conn, ~p"/account/voting", %{
                 consent: choice,
                 version: VotingConsent.version()
               }),
               422
             ) =~ "Please check"
    end

    assert redirected_to(
             post(conn, ~p"/account/voting", %{
               consent: "true",
               version: VotingConsent.version(),
               user_id: other.id,
               return_to: "https://evil.example/"
             })
           ) == "/"

    assert VotingConsent.accepted?(Repo.reload!(user))
    refute VotingConsent.accepted?(Repo.reload!(other))
  end

  test "first vote opens an unchecked prompt without submitting an answer, and later votes need no prompt",
       %{conn: conn} do
    user = user_fixture(%{voting_consented_at: nil})
    statement = statement_fixture()
    conn = log_in_user(conn, user)
    {:ok, view, _} = live(conn, ~p"/p/#{statement.slug}")
    assert has_element?(view, "#cast-vote-for[phx-click='open-voting-consent']")
    refute has_element?(view, "#cast-vote-for[phx-value-response]")
    view |> element("#cast-vote-for") |> render_click()
    assert has_element?(view, "#voting-consent-modal")
    assert has_element?(view, "#voting-consent-checkbox[required]")
    refute has_element?(view, "#voting-consent-checkbox[checked]")
    refute Votes.get_by(author_id: user.author_id, statement_id: statement.id)
    render_click(view, "close-voting-consent")
    refute has_element?(view, "#voting-consent-modal")
    refute VotingConsent.accepted?(Repo.reload!(user))

    path = ~p"/p/#{statement.slug}"

    assert redirected_to(
             post(conn, ~p"/account/voting", %{
               consent: "true",
               version: VotingConsent.version(),
               return_to: path
             })
           ) == path

    {:ok, enabled_view, _} = live(conn, path)

    assert has_element?(
             enabled_view,
             "#cast-vote-for[phx-click='vote'][phx-value-response='for']"
           )

    enabled_view |> element("#cast-vote-for") |> render_click()
    assert Votes.get_by(author_id: user.author_id, statement_id: statement.id).answer == :for
    refute has_element?(enabled_view, "#voting-consent-modal")

    assert redirected_to(post(conn, ~p"/account/voting/withdraw")) == "/settings"
    enabled_view |> element("#cast-vote-against") |> render_click()
    refute Votes.get_by(author_id: user.author_id, statement_id: statement.id)
    refute VotingConsent.accepted?(Repo.reload!(user))
  end

  test "Council uses the shared consent and keeps withdrawal available for old approvals", %{
    conn: conn
  } do
    user = user_fixture()

    user =
      Repo.update!(
        Ecto.Changeset.change(user, voting_consent_version: "private-voting-2026-12-04")
      )

    conn = log_in_user(conn, user)
    assert {:error, {:redirect, %{to: consent_path}}} = live(conn, "/council")
    assert consent_path == "/account/voting?return_to=%2Fcouncil"
    html = conn |> get(consent_path) |> html_response(200)
    assert html =~ "My Council delegations"
    assert Floki.find(Floki.parse_document!(html), "a[href='/explore']") != []
    refute html =~ "checked="
    {:ok, settings, _} = live(conn, "/settings")
    assert has_element?(settings, "#withdraw-voting-consent")

    assert redirected_to(
             post(conn, "/account/voting", %{
               consent: "true",
               version: VotingConsent.version(),
               return_to: "/council"
             })
           ) == "/council"

    {:ok, council, _} = live(conn, "/council")
    assert has_element?(council, "#council-onboarding")
    refute has_element?(council, "#voting-consent-checkbox")

    # An existing Council socket must also respect withdrawal in another tab.
    {:ok, _} = VotingConsent.withdraw(user)
    render_click(council, "add-person", %{"id" => user_fixture().author_id})
    assert has_element?(council, "#voting-consent-modal")
    assert YouCongress.Councils.delegate_ids(user.author_id) == []
  end

  test "OAuth and registration do not carry pre-consent votes", %{conn: conn} do
    keys = [:google_client_id, :google_callback_url]
    previous = Map.new(keys, &{&1, Application.get_env(:you_congress, &1)})

    on_exit(fn ->
      Enum.each(previous, fn {key, value} -> Application.put_env(:you_congress, key, value) end)
    end)

    Application.put_env(:you_congress, :google_client_id, "test-client")

    Application.put_env(
      :you_congress,
      :google_callback_url,
      "http://localhost/auth/google/callback"
    )

    payload =
      Jason.encode!(%{
        delegate_ids: [456],
        council: %{lists: [%{name: "Private Council choice"}]},
        votes: %{one: %{statement_id: 123, answer: "against"}},
        reconsideration: %{responses: %{secret: "private response"}}
      })

    html = conn |> get(~p"/sign_up?#{%{pending_actions: payload}}") |> html_response(200)
    refute html =~ "private response"
    refute html =~ "Private Council choice"
    refute html =~ "against"
    oauth = get(conn, ~p"/auth/google?#{%{pending_actions: payload}}")
    stored = get_session(oauth, :oauth_pending_actions) |> Jason.decode!()
    assert stored["votes"] == %{}
    refute Map.has_key?(stored, "reconsideration")
    refute Map.has_key?(stored, "council")
    assert stored["delegate_ids"] == []
  end
end
