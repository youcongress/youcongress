defmodule YouCongressWeb.ReconsiderLiveTest do
  use YouCongressWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import YouCongress.AccountsFixtures
  import YouCongress.AuthorsFixtures
  import YouCongress.StatementsFixtures

  alias YouCongress.Accounts
  alias YouCongress.Authors
  alias YouCongress.Opinions.Opinion
  alias YouCongress.Reconsiderations
  alias YouCongress.Repo

  setup do
    creator = creator_fixture()
    statement = statement_fixture(%{title: "Cities should remove private cars from downtown"})

    delegate =
      author_fixture(%{
        name: "Featured guest",
        bio: "Explains better ways to design city streets"
      })

    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        creator,
        %{
          "title" => "Rethinking city streets",
          "content_url" => "https://example.com/article",
          "content_type" => "article"
        },
        [statement.id],
        [delegate.id]
      )

    %{
      creator: creator,
      delegate: delegate,
      statement: statement,
      reconsideration: reconsideration
    }
  end

  test "Reconsider stays in English for Spanish titles and legacy language links",
       %{conn: conn} = context do
    Repo.update!(Ecto.Changeset.change(context.reconsideration, title: "¿Es consciente la IA?"))
    [item] = context.reconsideration.reconsideration_statements
    Repo.update!(Ecto.Changeset.change(item, statement_title: "AI might become conscious"))

    for suffix <- ["", "?lang=es", "?lang=en"] do
      {:ok, view, _} = live(conn, reconsideration_path(context) <> suffix)
      assert has_element?(view, "#reconsider-page[lang=en] h1", "¿Es consciente la IA?")
      assert has_element?(view, "#reconsider-form", "AI might become conscious")
      assert has_element?(view, "#reconsider-email-form", "Email me a code")
      refute has_element?(view, "#reconsider-language")
      refute has_element?(view, "#reconsider-page a[href*='lang=']")
    end
  end

  test "the signed-in submission route still requires authentication and consent",
       %{conn: conn} = context do
    {:ok, view, html} = live(conn, reconsideration_path(context))

    assert html =~ "Rethinking city streets"
    assert html =~ "Before this article"
    assert has_element?(view, "#reconsider-creator-attribution", "Created on YouCongress by")
    refute has_element?(view, "#reconsider-share-banner")
    assert has_element?(view, "#reconsider-auth", "Save to your account")
    assert has_element?(view, "#reconsider-auth a", "Continue with Google")
    refute has_element?(view, "#reconsider-enable-voting")
    refute has_element?(view, "#reconsider-form[phx-submit]")
    refute has_element?(view, "fieldset[id^=statement-][disabled]")
    refute has_element?(view, "#reconsider-form input[type=radio][phx-click]")
    refute has_element?(view, "#reconsider-delegates")
    assert has_element?(view, "#reconsider-page[phx-hook=ReconsiderDraft]")
    assert has_element?(view, "#reconsider-auth a[href='/privacy-policy']")

    params = %{
      "response" => %{
        "answers" => %{
          to_string(context.statement.id) => %{"before" => "against", "after" => "for"}
        },
        "delegate_ids" => []
      }
    }

    html = render_submit(view, "submit", params)
    assert html =~ "No vote has been recorded."
    assert html =~ "Log in with Google"
    assert html =~ "Create an account"
    assert has_element?(view, "#reconsider-email-form input[type=email]")
    assert html =~ URI.encode_www_form(URI.encode_www_form(reconsideration_path(context)))
    refute html =~ "pending_actions="
    refute html =~ "Community result"
  end

  test "guest submission is sessionless, strips analytics and can be claimed only once",
       %{conn: conn} = context do
    path = reconsideration_path(context)
    page = get(conn, path)
    assert page.assigns.guest_questionnaire
    refute page.resp_body =~ "plausible.io/js"
    assert page.resp_body =~ "Auto-counted when complete"
    assert page.resp_body =~ "Privacy and your rights"
    refute page.resp_cookies["_you_congress_reconsider"]
    assert get_resp_header(page, "referrer-policy") == ["no-referrer"]

    params = %{
      "page" => context.reconsideration.id,
      "action" => "save",
      "request" => Ecto.UUID.generate(),
      "time" => System.system_time(:second),
      "answers" => %{
        to_string(context.statement.id) => %{"before" => "against", "after" => "for"}
      }
    }

    assert json_response(post(conn, "/reconsider/anonymous", params), 422)
    resp = conn |> put_req_header("x-reconsider", "1") |> post("/reconsider/anonymous", params)
    assert %{"receipt" => receipt} = json_response(resp, 200)
    assert get_resp_header(resp, "cache-control") == ["no-store"]
    assert get_resp_header(resp, "set-cookie") == []
    {:ok, view, _} = live(page)
    render_hook(view, "guest-counted", %{"counted" => true, "version" => 0})
    assert has_element?(view, "#reconsider-summary", "1 of 1 changed")

    assert has_element?(
             view,
             "#reconsider-segments [phx-value-segment=all][aria-pressed=true]",
             "All (1)"
           )

    assert has_element?(view, "#reconsider-segments", "Anonymous (1)")
    refute has_element?(view, "#reconsider-segments [phx-value-segment=unverified]")
    assert has_element?(view, "[id^=transition-]", "1 response (100%)")
    user = user_fixture()
    {:ok, signed_in, _} = live(log_in_user(build_conn(), user), path)
    refute Reconsiderations.participated?(context.reconsideration.id, user.author_id)
    render_hook(signed_in, "claim-guest", %{"receipt" => receipt})
    assert has_element?(signed_in, "#your-response-#{context.statement.id}", "Now: For")
    assert_push_event(signed_in, "guest-transferred", %{})
    assert Reconsiderations.stats(context.reconsideration).counts == %{"all" => 1, "phone" => 1}
  end

  test "the emailed code signs in an existing voter once, without submitting a vote",
       %{conn: conn} = context do
    user = context.creator
    {:ok, view, _} = live(conn, reconsideration_path(context))
    view |> form("#reconsider-email-form", email: user.email) |> render_submit()
    assert_received {:email, %{subject: "Your YouCongress sign-in code"} = message}
    [code] = Regex.run(~r/\b[0-9]{6}\b/, message.text_body)
    view |> form("#reconsider-code-form", code: code) |> render_submit()
    action = view |> element("#reconsider-sign-in") |> render()
    [path] = action |> Floki.parse_fragment!() |> Floki.attribute("action")
    token = List.last(String.split(path, "/"))
    assert {:ok, logged_in} = Accounts.consume_magic_login_token(token)
    assert logged_in.id == user.id
    assert :error = Accounts.consume_magic_login_token(token)
    refute Reconsiderations.participated?(context.reconsideration.id, user.author_id)
  end

  test "an exhausted email challenge does not create an account", %{conn: conn} = context do
    email = unique_user_email()
    {:ok, view, _} = live(conn, reconsideration_path(context))
    view |> form("#reconsider-email-form", email: email) |> render_submit()
    assert_received {:email, %{subject: "Your YouCongress sign-in code"} = message}
    incorrect = if message.text_body =~ "000000", do: "111111", else: "000000"

    for _ <- 1..5 do
      view |> form("#reconsider-code-form", code: incorrect) |> render_submit()
    end

    assert has_element?(view, "#reconsider-email [role=alert]", "Too many attempts")
    refute has_element?(view, "#reconsider-code-form")
    refute Accounts.get_user_by_email(email)
  end

  test "only managers see aggregate activity and a guest cannot report a save",
       %{conn: conn} = context do
    {:ok, view, _} = live(conn, reconsideration_path(context))
    refute has_element?(view, "#reconsider-counts")

    for stage <- ~w(visit started started completed sign_in signed_in saved) do
      render_hook(view, "progress", %{"stage" => stage})
    end

    counts = YouCongress.Reconsiderations.Counts.totals(context.reconsideration.id)
    assert counts == %{"visit" => 1, "started" => 1, "completed" => 1, "sign_in" => 1}

    {:ok, manager, _} = live(log_in_user(conn, context.creator), reconsideration_path(context))
    assert has_element?(manager, "#reconsider-counts", "Voting activity")
    render_hook(manager, "progress", %{"stage" => "visit"})
    assert counts == YouCongress.Reconsiderations.Counts.totals(context.reconsideration.id)
  end

  test "a manager sees live guest saves, edits, transfers and withdrawal without refreshing",
       %{conn: conn} = c do
    alias YouCongress.Reconsiderations.Guest
    page = c.reconsideration
    id = c.statement.id

    {:ok, view, _} =
      live(log_in_user(conn, c.creator), reconsideration_path(c) <> "?results=true")

    assert has_element?(view, "#reconsider-participants", "0 participants")
    answers = %{to_string(id) => %{"before" => "against", "after" => "for"}}
    time = System.system_time(:second)
    {:ok, token} = Guest.save(page, answers, Ecto.UUID.generate(), time)
    assert has_element?(view, "#reconsider-participants", "1 participant")
    assert has_element?(view, "#transition-#{id}-against-for", "1 response (100%)")
    for _ <- 1..2, do: Guest.save(page, answers, Ecto.UUID.generate(), time)
    assert has_element?(view, "#reconsider-participants", "3 participants")
    assert has_element?(view, "#transition-#{id}-against-for", "3 responses")
    assert has_element?(view, "#reconsider-segments", "Anonymous (3)")

    {:ok, replacement} =
      Guest.save(
        page,
        put_in(answers, [to_string(id), "after"], "against"),
        Ecto.UUID.generate(),
        time,
        token
      )

    assert has_element?(view, "#transition-#{id}-against-for", "2 responses")
    assert has_element?(view, "#reconsider-results", "67%")
    user = user_fixture()
    {:ok, _} = Reconsiderations.claim_anonymous(page, user, replacement, nil)
    assert has_element?(view, "#reconsider-participants", "3 participants")
    {:ok, _} = YouCongress.Privacy.VotingConsent.withdraw(user)
    assert has_element?(view, "#reconsider-participants", "2 participants")
    assert has_element?(view, "#transition-#{id}-against-for", "2 responses (100%)")
    assert has_element?(view, "#reconsider-segments", "Phone verified (0)")
  end

  test "a single response moves between filters and empty groups never show a percentage",
       %{conn: conn} = c do
    id = c.statement.id

    {:ok, view, _} =
      live(log_in_user(conn, c.creator), reconsideration_path(c) <> "?results=true")

    assert has_element?(view, "#reconsider-summary", "No responses yet.")

    for name <- ~w(all anonymous email phone) do
      assert has_element?(view, "#reconsider-segments [phx-value-segment=#{name}]", "(0)")
    end

    unverified = "#reconsider-segments [phx-value-segment=unverified]"
    refute has_element?(view, unverified)

    user = user_fixture(%{}, nil, false)
    answers = %{to_string(id) => %{"before" => "against", "after" => "against"}}
    {:ok, _} = Reconsiderations.submit_response(c.reconsideration, user, answers, [])
    assert has_element?(view, unverified, "Unverified (1)")
    view |> element(unverified) |> render_click()
    assert has_element?(view, unverified <> "[aria-pressed=true]")

    {:ok, email} = Accounts.confirm_user_email(user)
    refute has_element?(view, unverified)

    assert has_element?(
             view,
             "#reconsider-segments [phx-value-segment=all][aria-pressed=true]",
             "All (1)"
           )

    selector = "#reconsider-segments [phx-value-segment=email]"
    assert has_element?(view, selector, "Email verified (1)")
    view |> element(selector) |> render_click()
    assert has_element?(view, "#reconsider-summary", "0%")
    assert has_element?(view, "#transition-#{id}-against-against", "1 response (100%)")

    {:ok, _} = Accounts.confirm_user_phone(email)
    assert has_element?(view, selector <> "[aria-pressed=true]", "Email verified (0)")
    assert has_element?(view, "#reconsider-summary", "No responses yet.")
    refute has_element?(view, "#reconsider-summary", "%")
    refute has_element?(view, "#community-transitions-#{id}")
    view |> element("#reconsider-segments [phx-value-segment=phone]") |> render_click()
    assert has_element?(view, "#reconsider-summary", "0 of 1 changed")
    assert has_element?(view, "#transition-#{id}-against-against", "1 response (100%)")
  end

  test "a participant without consent can draft answers but cannot send or save them",
       %{conn: conn} = context do
    participant = user_fixture(%{voting_consented_at: nil})
    {:ok, view, _html} = live(log_in_user(conn, participant), reconsideration_path(context))

    refute has_element?(view, "#reconsider-enable-voting")
    refute has_element?(view, "fieldset[id^=statement-][disabled]")
    refute has_element?(view, "#reconsider-form input[type=radio][phx-click]")
    refute has_element?(view, "#reconsider-delegates")
    refute has_element?(view, "#reconsider-form[phx-submit]")
    assert has_element?(view, "#reconsider-consent-link")

    render_click(view, "select-answer", %{
      "statement-id" => to_string(context.statement.id),
      "moment" => "before",
      "answer" => "for"
    })

    assert has_element?(view, "#voting-consent-modal")
    refute has_element?(view, "#reconsider-form input[type=radio][checked]")
  end

  test "a visitor is directed to sign up before creating a Reconsider page", %{conn: conn} do
    assert {:error,
            {:redirect,
             %{
               flash: %{"error" => "You must sign up to access this page."},
               to: "/sign_up?return_to=%2Freconsider%2Fnew"
             }}} = live(conn, ~p"/reconsider/new")
  end

  test "the creator sees a share banner with article instructions", %{conn: conn} = context do
    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    assert has_element?(view, "#reconsider-share-banner", "Share this link with your audience")

    assert has_element?(
             view,
             "#reconsider-share-banner",
             "Add a link or button to this page in your article."
           )

    assert has_element?(
             view,
             "#reconsider-share-banner [data-copy-current-url][data-copy-url='#{reconsideration_path(context)}']",
             "Copy link"
           )
  end

  test "only an admin can clear results and participants return to the voting form", c do
    path = reconsideration_path(c)
    participant = user_fixture()
    {:ok, guest, _} = live(c.conn, path)
    {:ok, voter, _} = live(log_in_user(build_conn(), participant), path)
    refute has_element?(guest, "#reconsider-participants")
    refute has_element?(voter, "#reconsider-participants")

    answers = %{to_string(c.statement.id) => %{"before" => "for", "after" => "against"}}
    render_submit(voter, "submit", %{"response" => %{"answers" => answers}})
    assert has_element?(voter, "#reconsider-participants", "1 participant")
    refute has_element?(guest, "#reconsider-participants")

    {:ok, creator, _} = live(log_in_user(build_conn(), c.creator), path <> "?results=true")

    for view <- [guest, voter, creator] do
      refute has_element?(view, "#reconsider-delete-all-results")
      render_click(view, "delete-all-results", %{"version" => "0"})
    end

    assert has_element?(creator, "#reconsider-participants", "1 participant")

    {:ok, admin, _} = live(log_in_user(build_conn(), admin_fixture()), path <> "?results=true")

    assert has_element?(
             admin,
             "#reconsider-delete-all-results[data-confirm]",
             "Delete all results"
           )

    admin |> element("#reconsider-delete-all-results") |> render_click()
    assert has_element?(admin, "#reconsider-summary", "No responses yet.")
    refute has_element?(admin, "#reconsider-delete-all-results")
    assert has_element?(creator, "#reconsider-summary", "No responses yet.")
    render_hook(guest, "guest-counted", %{"counted" => true, "version" => 0})
    refute has_element?(guest, "#reconsider-results")
    assert has_element?(voter, "#reconsider-form")
    refute has_element?(voter, "#reconsider-results")
    refute has_element?(voter, "#reconsider-participants")
    render_submit(voter, "submit", %{"response" => %{"answers" => answers}})
    assert has_element?(admin, "#reconsider-participants", "1 participant")
  end

  test "an admin can share a reconsideration and see its results without responding",
       %{
         conn: conn
       } = context do
    participant = user_fixture()
    admin = admin_fixture()

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               participant,
               %{
                 to_string(context.statement.id) => %{
                   "before" => "against",
                   "after" => "for"
                 }
               },
               []
             )

    conn = log_in_user(conn, admin)
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    assert has_element?(view, "#reconsider-share-banner", "Share this link with your audience")
    assert has_element?(view, "#reconsider-see-results", "See results")

    view
    |> element("#reconsider-see-results")
    |> render_click()

    assert_patch(view, reconsideration_path(context) <> "?results=true")
    assert has_element?(view, "#reconsider-results", "Community result")
  end

  test "the creator can see results without submitting a response", %{conn: conn} = context do
    participant = user_fixture()

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               participant,
               %{
                 to_string(context.statement.id) => %{
                   "before" => "against",
                   "after" => "for"
                 }
               },
               []
             )

    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    assert has_element?(view, "#reconsider-see-results", "See results")
    refute has_element?(view, "#reconsider-results")

    view
    |> element("#reconsider-see-results")
    |> render_click()

    assert_patch(view, reconsideration_path(context) <> "?results=true")
    assert has_element?(view, "#reconsider-results", "Community result")
    refute has_element?(view, "#your-response-#{context.statement.id}")
    assert has_element?(view, "#reconsider-see-results", "Hide results")

    view
    |> element("#reconsider-see-results")
    |> render_click()

    assert_patch(view, reconsideration_path(context))
    refute has_element?(view, "#reconsider-results")
    assert has_element?(view, "#reconsider-see-results", "See results")
  end

  test "the creator who has submitted a response does not see a results toggle",
       %{conn: conn} =
         context do
    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               context.creator,
               %{
                 to_string(context.statement.id) => %{
                   "before" => "against",
                   "after" => "for"
                 }
               },
               []
             )

    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    assert has_element?(view, "#reconsider-results", "Community result")
    refute has_element?(view, "#reconsider-see-results")
  end

  test "the creator sees video sharing instructions for a video page", %{conn: conn} = context do
    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        context.creator,
        %{
          "title" => "A case presented on video",
          "content_url" => "https://www.youtube.com/watch?v=RIJJB5B2lHU",
          "content_type" => "video"
        },
        [context.statement.id],
        []
      )

    conn = log_in_user(conn, context.creator)

    {:ok, view, _html} =
      live(conn, "/@#{context.creator.author.username}/r/#{reconsideration.slug}")

    assert has_element?(
             view,
             "#reconsider-share-banner",
             "Add this link to your video's description or pin it in a comment."
           )
  end

  test "requests YouTube playback only after Play video and allows the player to be unloaded",
       %{
         conn: conn
       } = context do
    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        context.creator,
        %{
          "title" => "A case presented on video",
          "content_url" => "https://www.youtube.com/watch?v=RIJJB5B2lHU",
          "content_type" => "video"
        },
        [context.statement.id],
        []
      )

    {:ok, view, html} =
      live(conn, "/@#{context.creator.author.username}/r/#{reconsideration.slug}")

    refute has_element?(view, "iframe")
    refute html =~ "https://www.youtube-nocookie.com/embed/"
    refute html =~ "i.ytimg.com"

    assert has_element?(
             view,
             "#load-reconsider-video img[src='/reconsider/#{reconsideration.slug}/thumbnail']"
           )

    assert has_element?(view, "#load-reconsider-video", "Play video")
    refute has_element?(view, "a", "Watch on YouTube")

    assert has_element?(
             view,
             "#reconsider-video-privacy a[href='/privacy-policy#youtube-videos']"
           )

    view |> element("#load-reconsider-video") |> render_click()

    assert has_element?(
             view,
             "#reconsider-youtube-video[src='https://www.youtube-nocookie.com/embed/RIJJB5B2lHU?autoplay=1'][allow*='autoplay']"
           )

    assert has_element?(view, ".mx-auto.max-w-lg #reconsider-youtube-video")
    refute has_element?(view, "#load-reconsider-video")
    refute has_element?(view, "#reconsider-video-preview")
    refute html =~ "Open the original video"
    view |> element("#unload-reconsider-video") |> render_click()
    refute has_element?(view, "iframe")
    assert has_element?(view, "#load-reconsider-video", "Play video")
    assert has_element?(view, "#reconsider-video-preview")
    refute render(view) =~ "https://www.youtube-nocookie.com/embed/"
  end

  test "keeps the original link for non-YouTube videos", %{conn: conn} = context do
    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        context.creator,
        %{
          "title" => "A video hosted elsewhere",
          "content_url" => "https://example.com/video",
          "content_type" => "video"
        },
        [context.statement.id],
        []
      )

    {:ok, view, _html} =
      live(conn, "/@#{context.creator.author.username}/r/#{reconsideration.slug}")

    assert has_element?(
             view,
             "a[href='https://example.com/video']",
             "Open the original video"
           )

    refute has_element?(view, "#reconsider-youtube-video")
  end

  test "an authenticated participant sees personal and combined results with two participants",
       %{conn: conn} = context do
    prior_participant = user_fixture()
    Repo.update!(Ecto.Changeset.change(context.statement, opinions_count: 134))

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               prior_participant,
               %{
                 to_string(context.statement.id) => %{
                   "before" => "against",
                   "after" => "for"
                 }
               },
               [context.delegate.id]
             )

    participant = user_fixture()
    conn = log_in_user(conn, participant)
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    assert has_element?(
             view,
             "#statement-#{context.statement.id} legend",
             context.statement.title
           )

    refute has_element?(view, "#reconsider-form", "(134 opinions)")

    params = %{
      "response" => %{
        "answers" => %{
          to_string(context.statement.id) => %{"before" => "for", "after" => "for"}
        },
        "delegate_ids" => [context.delegate.id]
      }
    }

    html = render_submit(view, "submit", params)
    assert html =~ "Community result"
    assert html =~ "w-percent-50"
    refute html =~ ~s(style="width: 50%")

    assert has_element?(
             view,
             "#result-#{context.statement.id} h2 a[href='/p/#{context.statement.slug}']"
           )

    assert has_element?(view, "#result-#{context.statement.id} h2", "(134 opinions)")
    assert has_element?(view, "#reconsider-public-opinions h3", "(134 opinions)")

    assert has_element?(
             view,
             "#community-transitions-#{context.statement.id}",
             "1 response (50%)"
           )

    assert has_element?(view, "#reconsider-summary", "1 of 2 changed")

    assert has_element?(view, "#your-response-#{context.statement.id}", "Your response")
    assert has_element?(view, "#your-response-#{context.statement.id}", "Unchanged")

    assert %{"saved" => 1} =
             YouCongress.Reconsiderations.Counts.totals(context.reconsideration.id)

    refute has_element?(view, "#delegation-results")
    refute YouCongress.Delegations.delegating?(participant.author_id, context.delegate.id)
    refute html =~ "self-reported result"

    assert has_element?(
             view,
             "#remove-reconsider-response",
             "Remove my response"
           )

    html =
      view
      |> element("#remove-reconsider-response")
      |> render_click()

    assert html =~ "Removing your response"
    assert html =~ ~s(id="reconsider-form")
    refute html =~ ~s(id="reconsider-results")

    assert_removal_finished(view)
    assert has_element?(view, "#reconsider-form")
    assert has_element?(view, "#reconsider-form button[type=submit]:not([disabled])")
  end

  test "publishes the comment with the response and restores a pre-existing public opinion on removal",
       %{conn: conn} = context do
    user = user_fixture()
    conn = log_in_user(conn, user)
    id = context.statement.id
    {:ok, statement_view, _} = live(conn, "/p/#{context.statement.slug}")
    render_submit(statement_view, "post", %{"comment" => "My original opinion"})
    original = YouCongress.Votes.get_current_user_vote(id, user.author_id)

    {:ok, view, _} = live(conn, reconsideration_path(context))
    assert has_element?(view, "[data-reconsider-comment-field][hidden]")

    render_click(view, "select-answer", %{
      "statement-id" => to_string(id),
      "moment" => "after",
      "answer" => "for"
    })

    assert has_element?(view, "[data-reconsider-comment-field]:not([hidden])")
    assert has_element?(view, "#reconsider-comment-disclosure-#{id}", "under your name")

    answers = %{
      "before" => "against",
      "after" => "for",
      "comment" => String.duplicate("x", 10_001)
    }

    params = %{"response" => %{"answers" => %{to_string(id) => answers}}}
    render_submit(view, "submit", params)
    refute has_element?(view, "#reconsider-results")
    assert YouCongress.Votes.get_current_user_vote(id, user.author_id) == original

    params =
      put_in(params, ["response", "answers", to_string(id), "comment"], "My Reconsider opinion")

    render_submit(view, "submit", params)

    assert has_element?(view, "#reconsider-public-opinions li", "For My Reconsider opinion")
    refute has_element?(view, "#reconsider-comment-#{id}")
    vote = YouCongress.Votes.get_current_user_vote(id, user.author_id)
    assert vote.opinion_id != original.opinion_id
    assert vote.answer == :for

    render_click(view, "remove-response")
    assert_removal_finished(view)
    refute Repo.get(Opinion, vote.opinion_id)
    restored = YouCongress.Votes.get_current_user_vote(id, user.author_id)
    assert restored.opinion_id == original.opinion_id
    assert restored.answer == :abstain

    {:ok, public_view, _} = live(build_conn(), "/p/#{context.statement.slug}?source=users")
    assert has_element?(public_view, "#statement-opinions", "My original opinion")
    refute has_element?(public_view, "#statement-opinions", "My Reconsider opinion")
  end

  test "the public feed shows opinions from this Reconsider's participants",
       %{conn: conn} = context do
    second = statement_fixture()
    first = context.statement

    {:ok, page} =
      Reconsiderations.create_reconsideration(
        context.creator,
        %{
          "title" => "Two proposals",
          "content_url" => "https://example.com/two",
          "content_type" => "article"
        },
        [first.id, second.id],
        []
      )

    participant = user_fixture()
    {:ok, participant_view, _} = live(log_in_user(build_conn(), participant), "/p/#{first.slug}")
    render_submit(participant_view, "post", %{"comment" => "Posted on the statement"})

    outsider = user_fixture()
    {:ok, outsider_view, _} = live(log_in_user(build_conn(), outsider), "/p/#{first.slug}")

    render_submit(outsider_view, "post", %{
      "comment" => "Posted by a different page's participant"
    })

    assert {:ok, _} =
             Reconsiderations.submit_response(
               context.reconsideration,
               outsider,
               %{first.id => %{"before" => "for", "after" => "against"}},
               []
             )

    answers = %{
      first.id => %{"before" => "for", "after" => "against"},
      second.id => %{"before" => "against", "after" => "abstain"}
    }

    user = user_fixture()
    assert {:ok, _} = Reconsiderations.submit_response(page, participant, answers, [])
    answers = update_in(answers[first.id], &Map.put(&1, "comment", "Posted on Reconsider"))
    assert {:ok, _} = Reconsiderations.submit_response(page, user, answers, [])

    path = "/@#{context.creator.author.username}/r/#{page.slug}"
    conn = log_in_user(conn, user)
    {:ok, view, _} = live(conn, path)

    assert has_element?(
             view,
             "#reconsider-public-opinions li:first-child",
             "Against Posted on Reconsider"
           )

    assert has_element?(
             view,
             "#reconsider-public-opinions li:nth-child(2)",
             "Posted on the statement"
           )

    refute has_element?(
             view,
             "#reconsider-public-opinions li",
             "Posted by a different page's participant"
           )

    assert has_element?(
             view,
             "#reconsider-public-opinions",
             "No public opinions from participants yet."
           )

    refute YouCongress.Votes.get_current_user_vote(second.id, user.author_id).opinion_id

    {:ok, statement_view, _} = live(conn, "/p/#{first.slug}")
    render_click(statement_view, "delete-comment")
    {:ok, fresh_view, _} = live(conn, path)
    refute has_element?(fresh_view, "#reconsider-public-opinions", "Posted on Reconsider")
    assert has_element?(fresh_view, "#reconsider-public-opinions", "Posted on the statement")

    assert {:ok, :removed} = Reconsiderations.remove_response(page, participant)
    {:ok, fresh_view, _} = live(conn, path)
    refute has_element?(fresh_view, "#reconsider-public-opinions li", "Posted on the statement")

    {:ok, public_view, _} = live(build_conn(), "/p/#{first.slug}?source=users")
    assert has_element?(public_view, "#statement-opinions", "Posted on the statement")
  end

  test "an authenticated user can build a shareable page", %{conn: conn} = context do
    user = user_fixture() |> with_username()
    conn = log_in_user(conn, user)
    {:ok, view, html} = live(conn, ~p"/reconsider/new")
    assert html =~ "Create a Reconsider page"
    refute html =~ "For creators"
    assert has_element?(view, "#reconsider-back[href='/reconsider']", "back")
    assert has_element?(view, "#reconsideration_content_url[placeholder='https://...']")

    assert has_element?(
             view,
             "#reconsideration_hide_creator_attribution:not([checked])"
           )

    select_statement(view, context.statement, "private cars")

    params = %{
      "reconsideration" => %{
        "title" => "A second city-streets article",
        "description" => "Consider the evidence.",
        "content_url" => "https://example.com/second-article",
        "content_type" => "article",
        "hide_creator_attribution" => "true"
      }
    }

    render_submit(view, "save", params)

    path = "/@#{user.author.username}/r/a-second-city-streets-article"
    assert_redirect(view, path)

    {:ok, show_view, show_html} = live(conn, path)
    refute has_element?(show_view, "#reconsider-creator-attribution")
    refute show_html =~ "Created on YouCongress by"
  end

  test "creator form keeps its references when validation fails", %{conn: conn} = context do
    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, ~p"/reconsider/new")
    select_statement(view, context.statement, "private cars")

    html =
      render_submit(view, "save", %{
        "reconsideration" => %{
          "title" => "Invalid URL example",
          "description" => "",
          "content_url" => "not-a-url",
          "content_type" => "article"
        }
      })

    assert has_element?(
             view,
             "[phx-feedback-for='reconsideration[content_url]']",
             "must be a valid HTTP or HTTPS URL"
           )

    assert html =~ context.statement.title
    assert has_element?(view, "#selected-statement-#{context.statement.id}")
  end

  test "creator form shows both character limits and preserves overlong text for editing",
       %{conn: conn} = context do
    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, ~p"/reconsider/new")

    assert has_element?(
             view,
             "label[for=reconsideration_title]",
             "Title (maximum 90 characters)"
           )

    assert has_element?(view, "#title-count", "0 / 90")

    assert has_element?(
             view,
             "label[for=reconsideration_description]",
             "Short description (maximum 400 characters)"
           )

    assert has_element?(view, "#description-count", "0 / 400")
    select_statement(view, context.statement, "private cars")

    description = String.duplicate("a", 401)

    html =
      render_submit(view, "save", %{
        "reconsideration" => %{
          "title" => String.duplicate("b", 91),
          "description" => description,
          "content_url" => "https://example.com/long-description",
          "content_type" => "article"
        }
      })

    assert has_element?(view, "#title-count", "91 / 90")
    assert html =~ "should be at most 90 character(s)"
    assert has_element?(view, "#reconsideration_description", description)
    assert has_element?(view, "#description-count", "401 / 400")

    assert has_element?(
             view,
             "[phx-feedback-for='reconsideration[description]']",
             "should be at most 400 character(s)"
           )

    refute html =~ "%{count}"

    view
    |> element("#reconsideration_title")
    |> render_change(%{"reconsideration" => %{"title" => String.duplicate("b", 90)}})

    assert has_element?(view, "#title-count", "90 / 90")
    refute render(view) =~ "should be at most 90 character(s)"
    assert render(view) =~ "should be at most 400 character(s)"

    edited = String.duplicate("😀", 398) <> "e\u0301"

    view
    |> element("#reconsideration_description")
    |> render_change(%{"reconsideration" => %{"description" => edited}})

    assert has_element?(view, "#description-count", "400 / 400")
    refute render(view) =~ "should be at most"

    view |> form("#new-reconsider-form") |> render_submit()
    assert_redirect(view, "/@#{context.creator.author.username}/r/#{String.duplicate("b", 70)}")
  end

  test "statements can be searched, selected, and removed",
       %{
         conn: conn
       } = context do
    second_statement = statement_fixture(%{title: "Nuclear power should be expanded rapidly"})

    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, ~p"/reconsider/new")

    select_statement(view, context.statement, "private cars")
    select_statement(view, second_statement, "nuclear power")

    assert has_element?(view, "#selected-statement-#{context.statement.id}")
    assert has_element?(view, "#selected-statement-#{second_statement.id}")

    view
    |> element("#selected-statement-#{context.statement.id} button")
    |> render_click()

    refute has_element?(view, "#selected-statement-#{context.statement.id}")

    refute has_element?(view, "#delegate-search")
  end

  test "the statement picker stops at three selections", %{conn: conn} = context do
    second_statement = statement_fixture(%{title: "Nuclear power should be expanded rapidly"})
    third_statement = statement_fixture(%{title: "Cities should build more tram lines"})

    conn = log_in_user(conn, context.creator)
    {:ok, view, html} = live(conn, ~p"/reconsider/new")

    assert html =~ "YouCongress statements (1–3)"

    select_statement(view, context.statement, "private cars")
    select_statement(view, second_statement, "nuclear power")
    select_statement(view, third_statement, "tram lines")

    refute has_element?(view, "#statement-search")
    assert render(view) =~ "maximum of three statements"
  end

  test "statement autocomplete supports keyboard selection", %{conn: conn} = context do
    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, ~p"/reconsider/new")

    view
    |> element("#statement-search")
    |> render_change(%{"statement_search" => "private cars"})

    assert has_element?(
             view,
             "#statement-search[aria-activedescendant='statement-result-#{context.statement.id}']"
           )

    view
    |> element("#statement-search")
    |> render_keydown(%{"key" => "Enter"})

    assert_push_event(view, "clear-autocomplete", %{id: "statement-search"})
    assert has_element?(view, "#selected-statement-#{context.statement.id}")
    refute has_element?(view, "#statement-results")
  end

  test "the legacy URL redirects permanently to the creator URL", %{conn: conn} = context do
    conn = get(conn, ~p"/reconsider/#{context.reconsideration.slug}")
    assert redirected_to(conn, 301) == reconsideration_path(context)
  end

  test "a normal user can open the creation form", %{conn: conn} do
    user = user_fixture() |> with_username()
    conn = log_in_user(conn, user)

    assert {:ok, _view, html} = live(conn, ~p"/reconsider/new")
    assert html =~ "Create a Reconsider page"
  end

  test "an admin can open the creation form", %{conn: conn} do
    admin = admin_fixture() |> with_username()
    conn = log_in_user(conn, admin)

    assert {:ok, _view, html} = live(conn, ~p"/reconsider/new")
    assert html =~ "Create a Reconsider page"
  end

  test "a user chooses a username before creating a page", %{conn: conn} do
    user_without_username = user_fixture()

    conn = log_in_user(conn, user_without_username)

    assert {:error, {:redirect, %{to: "/settings?return_to=%2Freconsider%2Fnew"}}} =
             live(conn, ~p"/reconsider/new")

    {:ok, settings_view, _html} = live(conn, ~p"/settings?return_to=/reconsider/new")

    render_submit(settings_view, "save_username", %{
      "author" => %{"username" => "new_creator"}
    })

    assert_redirect(settings_view, "/reconsider/new")
  end

  defp assert_removal_finished(view) do
    assert Enum.any?(1..100, fn _ ->
             if has_element?(
                  view,
                  "#flash-info",
                  "Your response has been removed."
                ) do
               true
             else
               Process.sleep(10)
               false
             end
           end)
  end

  defp creator_fixture do
    {:ok, creator} =
      user_fixture()
      |> Accounts.update_role("creator")

    with_username(creator)
  end

  defp with_username(user) do
    username = "alice_#{System.unique_integer([:positive])}" |> String.slice(0, 15)

    {:ok, author} =
      user.author_id
      |> Authors.get_author!()
      |> Authors.update_author(%{username: username})

    %{user | author: author}
  end

  defp reconsideration_path(context) do
    "/@#{context.creator.author.username}/r/#{context.reconsideration.slug}"
  end

  defp select_statement(view, statement, query) do
    view
    |> element("#statement-search")
    |> render_change(%{"statement_search" => query})

    assert has_element?(view, "#statement-result-#{statement.id}")

    view
    |> element("#statement-result-#{statement.id}")
    |> render_click()
  end
end
