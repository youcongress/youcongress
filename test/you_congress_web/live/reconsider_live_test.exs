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
  alias YouCongressWeb.SEO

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

  test "a guest cannot submit responses before authentication and consent",
       %{conn: conn} = context do
    {:ok, view, html} = live(conn, reconsideration_path(context))

    assert html =~ "Rethinking city streets"
    assert html =~ "Before this article"
    assert has_element?(view, "#reconsider-creator-attribution", "Created on YouCongress by")
    refute has_element?(view, "#reconsider-share-banner")
    assert html =~ "Sign in to record your response"
    refute has_element?(view, "#reconsider-enable-voting")
    refute has_element?(view, "#reconsider-form[phx-submit]")
    refute has_element?(view, "fieldset[id^=statement-][disabled]")
    refute has_element?(view, "#reconsider-form input[type=radio][phx-click]")
    refute has_element?(view, "#reconsider-delegates[disabled]")
    refute has_element?(view, "#suggested-delegates input[phx-click]")
    assert has_element?(view, "#suggested-delegate-#{context.delegate.id}")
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
    assert html =~ ~s(href="/sign_up?)
    assert html =~ URI.encode_www_form(URI.encode_www_form(reconsideration_path(context)))
    refute html =~ "pending_actions="
    refute html =~ "Community result"
  end

  test "a participant without consent can draft answers but cannot send or save them",
       %{conn: conn} = context do
    participant = user_fixture(%{voting_consented_at: nil})
    {:ok, view, _html} = live(log_in_user(conn, participant), reconsideration_path(context))

    refute has_element?(view, "#reconsider-enable-voting")
    refute has_element?(view, "fieldset[id^=statement-][disabled]")
    refute has_element?(view, "#reconsider-form input[type=radio][phx-click]")
    refute has_element?(view, "#reconsider-delegates[disabled]")
    refute has_element?(view, "#suggested-delegates input[phx-click]")
    assert has_element?(view, "#suggested-delegate-#{context.delegate.id}")
    refute has_element?(view, "#reconsider-form[phx-submit]")
    assert has_element?(view, "#reconsider-consent-link")

    render_click(view, "select-answer", %{
      "statement-id" => to_string(context.statement.id),
      "moment" => "before",
      "answer" => "for"
    })

    assert has_element?(view, "#voting-consent-modal")
    refute has_element?(view, "#reconsider-form input[type=radio][checked]")

    render_click(view, "toggle-delegate", %{"id" => to_string(context.delegate.id)})
    refute has_element?(view, "#suggested-delegates input[checked]")
    refute YouCongress.Delegations.delegating?(participant.author_id, context.delegate.id)
  end

  test "delegate names and pictures select them while quote counts link to their profiles",
       %{
         conn: conn
       } = context do
    for number <- 1..2 do
      Repo.insert!(%Opinion{
        author_id: context.delegate.id,
        content: "Sourced quote #{number}",
        source_url: "https://example.com/quotes/#{number}",
        twin: false
      })
    end

    # AI-generated sourced opinions are not real quotes and should not be counted.
    Repo.insert!(%Opinion{
      author_id: context.delegate.id,
      content: "Generated opinion",
      source_url: "https://example.com/generated",
      twin: true
    })

    {:ok, view, _html} = live(log_in_user(conn, user_fixture()), reconsideration_path(context))

    checkbox_id = "suggested-delegate-#{context.delegate.id}"

    assert has_element?(
             view,
             "#suggested-delegates label[for='#{checkbox_id}']",
             "Featured guest"
           )

    assert has_element?(
             view,
             "#suggested-delegate-name-row-#{context.delegate.id} > #delegate-quotes-#{context.delegate.id}[href='#{SEO.author_path(context.delegate)}'][target='_blank'][rel='noopener noreferrer'].underline",
             "(2 quotes)"
           )

    assert has_element?(
             view,
             "#suggested-delegate-bio-#{context.delegate.id}",
             "Explains better ways to design city streets"
           )

    view |> element("##{checkbox_id}") |> render_click()
    assert has_element?(view, "##{checkbox_id}[checked]")
  end

  test "participants can search and select any existing YouCongress author",
       %{
         conn: conn
       } = context do
    participant = user_fixture()

    searchable_author =
      author_fixture(%{
        name: "Independent trust expert",
        username: "trust_expert",
        bio: "Researches community decision making"
      })

    for number <- 1..7 do
      Repo.insert!(%Opinion{
        author_id: searchable_author.id,
        content: "Independent sourced quote #{number}",
        source_url: "https://example.com/independent-quotes/#{number}",
        twin: false
      })
    end

    conn = log_in_user(conn, participant)
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    before_selector =
      "input[name='response[answers][#{context.statement.id}][before]'][value='against']"

    view |> element(before_selector) |> render_click()

    view
    |> element("#reconsider-delegate-search")
    |> render_change(%{"delegate_search" => "Independent trust"})

    assert has_element?(
             view,
             "#reconsider-delegate-result-#{searchable_author.id}",
             "Independent trust expert"
           )

    assert has_element?(view, before_selector <> "[checked]")

    view
    |> element("#reconsider-delegate-result-#{searchable_author.id}")
    |> render_click()

    assert has_element?(view, "#selected-extra-delegate-#{searchable_author.id}")

    assert has_element?(
             view,
             "#selected-delegate-name-row-#{searchable_author.id} > #selected-delegate-quotes-#{searchable_author.id}[href='#{SEO.author_path(searchable_author)}'].underline",
             "(7 quotes)"
           )

    assert has_element?(
             view,
             "#selected-delegate-bio-#{searchable_author.id}",
             "Researches community decision making"
           )

    refute has_element?(view, "#selected-extra-delegate-#{searchable_author.id}", "@trust_expert")

    refute has_element?(view, "#reconsider-delegate-results")

    view
    |> element("#selected-extra-delegate-#{searchable_author.id} button")
    |> render_click()

    refute has_element?(view, "#selected-extra-delegate-#{searchable_author.id}")
    assert has_element?(view, before_selector <> "[checked]")

    view
    |> element("#reconsider-delegate-search")
    |> render_change(%{"delegate_search" => "Independent trust"})

    view
    |> element("#reconsider-delegate-result-#{searchable_author.id}")
    |> render_click()

    render_submit(view, "submit", %{
      "response" => %{
        "answers" => %{
          to_string(context.statement.id) => %{"before" => "against", "after" => "for"}
        },
        "delegate_ids" => [to_string(searchable_author.id)]
      }
    })

    assert has_element?(view, "#delegate-result-#{searchable_author.id}", "1 participant")
  end

  test "the trust picker is available without creator-suggested people",
       %{conn: conn} = context do
    {:ok, reconsideration} =
      Reconsiderations.create_reconsideration(
        context.creator,
        %{
          "title" => "Trust anyone",
          "content_url" => "https://example.com/anyone",
          "content_type" => "article"
        },
        [context.statement.id],
        []
      )

    {:ok, view, _html} =
      live(conn, "/@#{context.creator.author.username}/r/#{reconsideration.slug}")

    assert has_element?(view, "#reconsider-delegates", "Who would you trust to represent you?")
    assert has_element?(view, "#reconsider-delegate-search")
    assert has_element?(view, "#new-reconsider-person", "Can’t find someone? Add them")
  end

  test "a guest cannot stage a new person before authentication and consent",
       %{
         conn: conn
       } = context do
    name = "Guest staged expert #{System.unique_integer([:positive])}"
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    view
    |> element("#new-reconsider-person button")
    |> render_click()

    assert has_element?(view, "#voting-consent-modal")

    render_change(view, "new-person-change", %{
      "new_person" => %{"name" => name, "bio" => "Knows the issue well."}
    })

    render_click(view, "add-new-person")

    refute has_element?(view, "#selected-new-people", name)
    assert Authors.get_author_by(name: name) == nil

    render_submit(view, "submit", %{
      "response" => %{
        "answers" => %{
          to_string(context.statement.id) => %{"before" => "against", "after" => "for"}
        }
      }
    })

    assert has_element?(view, "#voting-consent-modal", "No vote has been recorded.")
    assert Authors.get_author_by(name: name) == nil
  end

  test "an authenticated participant creates a staged person with the response",
       %{
         conn: conn
       } = context do
    participant = user_fixture()
    name = "Authenticated expert #{System.unique_integer([:positive])}"
    conn = log_in_user(conn, participant)
    {:ok, view, _html} = live(conn, reconsideration_path(context))

    view
    |> element("#new-reconsider-person button")
    |> render_click()

    render_change(view, "new-person-change", %{
      "new_person" => %{"name" => name, "bio" => "A trusted specialist."}
    })

    view
    |> element("#new-reconsider-person button", "Add this person")
    |> render_click()

    render_submit(view, "submit", %{
      "response" => %{
        "answers" => %{
          to_string(context.statement.id) => %{"before" => "against", "after" => "for"}
        }
      }
    })

    author = Authors.get_author_by(name: name)
    assert author
    assert has_element?(view, "#delegate-result-#{author.id}", "1 participant")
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

  test "an authenticated participant sees community transitions separately from their response",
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
    {:ok, view, html} = live(conn, reconsideration_path(context))

    assert has_element?(view, "#statement-#{context.statement.id} legend", "(134 opinions)")

    assert has_element?(
             view,
             "#reconsider-delegates #delegate-council-list select[name='response[council_list_id]']"
           )

    assert has_element?(
             view,
             "#reconsider-delegates",
             "Your selections also help identify the most trusted people."
           )

    refute html =~ "These are global delegations."
    refute html =~ "Saving includes your nominations in rankings."

    params = %{
      "response" => %{
        "answers" => %{
          to_string(context.statement.id) => %{"before" => "for", "after" => "for"}
        },
        "delegate_ids" => []
      }
    }

    html = render_submit(view, "submit", params)
    assert html =~ "Community result"
    assert html =~ "50%"
    assert html =~ "w-percent-50"
    refute html =~ ~s(style="width: 50%")

    assert has_element?(
             view,
             "#result-#{context.statement.id} h2 a[href='/p/#{context.statement.slug}']"
           )

    assert has_element?(view, "#result-#{context.statement.id} h2", "(134 opinions)")
    assert has_element?(view, "#publish-opinion-#{context.statement.id}", "(134 opinions)")
    assert has_element?(view, "#reconsider-public-opinions h3", "(134 opinions)")

    assert has_element?(view, "#community-transitions-#{context.statement.id}")

    assert has_element?(
             view,
             "#transition-#{context.statement.id}-against-for",
             "Against → For 1 response (50%)"
           )

    assert has_element?(
             view,
             "#transition-#{context.statement.id}-for-for",
             "For → For 1 response (50%)"
           )

    assert has_element?(view, "#your-response-#{context.statement.id}", "Your response")
    assert has_element?(view, "#your-response-#{context.statement.id}", "Unchanged")
    assert has_element?(view, "#delegation-results", "Delegations chosen")

    assert has_element?(
             view,
             "#delegate-result-#{context.delegate.id}",
             "Featured guest (0 quotes) 1 participant (50%)"
           )

    assert has_element?(
             view,
             "#delegate-result-#{context.delegate.id} a[href='#{SEO.author_path(context.delegate)}'][target='_blank'][rel='noopener noreferrer']",
             "Featured guest (0 quotes)"
           )

    assert html =~ "self-reported result"

    assert has_element?(
             view,
             "#remove-reconsider-response",
             "Remove my response and delegations"
           )

    html =
      view
      |> element("#remove-reconsider-response")
      |> render_click()

    assert html =~ "Your response and delegations have been removed."
    assert has_element?(view, "#reconsider-form")
    refute has_element?(view, "#reconsider-results")
  end

  test "publishing updates the normal opinion only after an explicit per-statement submit",
       %{conn: conn} = context do
    user = user_fixture()
    conn = log_in_user(conn, user)
    id = context.statement.id
    {:ok, statement_view, _} = live(conn, "/p/#{context.statement.slug}")
    render_submit(statement_view, "post", %{"comment" => "My original opinion"})
    original = YouCongress.Votes.get_current_user_vote(id, user.author_id)

    {:ok, view, _} = live(conn, reconsideration_path(context))
    refute has_element?(view, "#reconsider-public-opinions")

    render_submit(view, "submit", %{
      "response" => %{
        "answers" => %{to_string(id) => %{"before" => "against", "after" => "for"}}
      }
    })

    assert has_element?(view, "#comment-#{id}", "My original opinion")
    assert has_element?(view, "#publish-opinion-#{id}", "Your current public vote is Abstain")
    assert has_element?(view, "#disclosure-#{id}", "Your before-vote stays private")
    assert has_element?(view, "#reconsider-public-opinions li", "My original opinion")
    refute has_element?(view, "#reconsider-public-opinions li", "Against")

    view |> form("#publish-opinion-#{id}", comment: "  ") |> render_submit()
    assert has_element?(view, "[role=status]", "Enter a comment")
    assert YouCongress.Votes.get_current_user_vote(id, user.author_id).answer == :abstain

    view |> form("#publish-opinion-#{id}", comment: "My updated opinion") |> render_submit()
    assert has_element?(view, "#reconsider-public-opinions li", "For My updated opinion")
    vote = YouCongress.Votes.get_current_user_vote(id, user.author_id)
    assert vote.opinion_id == original.opinion_id
    assert vote.answer == :for

    render_click(view, "remove-response")
    {:ok, public_view, _} = live(build_conn(), "/p/#{context.statement.slug}?source=users")
    assert has_element?(public_view, "#statement-opinions", "My updated opinion")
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
    assert {:ok, _} = Reconsiderations.submit_response(page, user, answers, [])

    path = "/@#{context.creator.author.username}/r/#{page.slug}"
    conn = log_in_user(conn, user)
    {:ok, view, _} = live(conn, path)

    assert has_element?(view, "#publish-opinion-#{second.id}")

    view
    |> form("#publish-opinion-#{first.id}", comment: "Posted on Reconsider")
    |> render_submit()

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

  test "deleting a public opinion keeps the after-vote private until the response is removed",
       %{conn: conn} = context do
    user = user_fixture()
    id = context.statement.id
    conn = log_in_user(conn, user)
    path = reconsideration_path(context)

    {:ok, [response]} =
      Reconsiderations.submit_response(
        context.reconsideration,
        user,
        %{id => %{"before" => "for", "after" => "abstain"}},
        []
      )

    {:ok, view, _} = live(conn, path)
    form = "#publish-opinion-#{id}"
    refute has_element?(view, "#{form} button", "Delete public opinion")

    view |> form(form, comment: "I am undecided") |> render_submit()
    assert has_element?(view, "#reconsider-public-opinions li", "Abstain I am undecided")

    vote = YouCongress.Votes.get_current_user_vote(id, user.author_id)

    assert {:error, :not_submitted} =
             Reconsiderations.PublicOpinions.delete(user_fixture(), response, vote)

    view |> element("#{form} button", "Delete public opinion") |> render_click()
    assert has_element?(view, "[role=status]", "Your after-vote is private")
    assert has_element?(view, "#your-response-#{id}", "Now: Abstain")
    assert has_element?(view, "#{form} button", "Publish comment")
    refute has_element?(view, "#reconsider-public-opinions li", "I am undecided")
    refute Repo.get(Opinion, vote.opinion_id)
    assert %{answer: :abstain, opinion_id: nil} = YouCongress.Votes.get_vote!(vote.id)

    {:ok, _, html} = live(build_conn(), "/p/#{context.statement.slug}?source=users")
    refute html =~ "I am undecided"

    render_click(view, "remove-response")
    refute YouCongress.Votes.get_current_user_vote(id, user.author_id)
  end

  test "only the owner can publish a saved after-vote and removed responses cannot publish",
       context do
    user = user_fixture()

    {:ok, [response]} =
      Reconsiderations.submit_response(
        context.reconsideration,
        user,
        %{
          to_string(context.statement.id) => %{"before" => "for", "after" => "abstain"}
        },
        []
      )

    assert {:error, :not_submitted} =
             Reconsiderations.PublicOpinions.publish(
               user_fixture(),
               response,
               "Some comment",
               nil
             )

    assert {:ok, vote} =
             Reconsiderations.PublicOpinions.publish(user, response, "My comment", nil)

    assert vote.answer == :abstain

    assert {:error, :opinion_changed} =
             Reconsiderations.PublicOpinions.publish(user, response, "From a stale tab", nil)

    assert {:ok, :removed} = Reconsiderations.remove_response(context.reconsideration, user)

    assert {:error, :not_submitted} =
             Reconsiderations.PublicOpinions.publish(
               user,
               response,
               "From a removed response",
               nil
             )

    assert YouCongress.Votes.get_vote!(vote.id).opinion_id == vote.opinion_id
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

    assert html =~ "must be a valid HTTP or HTTPS URL"
    assert html =~ context.statement.title
    assert has_element?(view, "#selected-statement-#{context.statement.id}")
  end

  test "creator form interpolates validation limits", %{conn: conn} = context do
    conn = log_in_user(conn, context.creator)
    {:ok, view, _html} = live(conn, ~p"/reconsider/new")
    select_statement(view, context.statement, "private cars")

    html =
      render_submit(view, "save", %{
        "reconsideration" => %{
          "title" => "A long description",
          "description" => String.duplicate("a", 1_001),
          "content_url" => "https://example.com/long-description",
          "content_type" => "article"
        }
      })

    assert html =~ "should be at most 1000 character(s)"
    refute html =~ "%{count}"
  end

  test "statements and delegates can be searched, selected, and removed",
       %{
         conn: conn
       } = context do
    second_statement = statement_fixture(%{title: "Nuclear power should be expanded rapidly"})

    delegate =
      author_fixture(%{
        name: "Ada Energy",
        username: "ada_energy",
        bio: "Writes about advanced reactors and clean grids"
      })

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

    view
    |> element("#delegate-search")
    |> render_change(%{"delegate_search" => "advanced reactors"})

    assert has_element?(view, "#delegate-result-#{delegate.id}")

    view
    |> element("#delegate-result-#{delegate.id}")
    |> render_click()

    assert has_element?(view, "#selected-delegate-#{delegate.id}")
    assert render(view) =~ "@ada_energy"

    view
    |> element("#selected-delegate-#{delegate.id} button")
    |> render_click()

    refute has_element?(view, "#selected-delegate-#{delegate.id}")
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

  test "delegate autocomplete ranks direct name matches first", %{conn: conn} = context do
    _ada =
      author_fixture(%{
        name: "Ada Colau",
        username: "ada_colau",
        bio: "Former mayor of Barcelona"
      })

    elon =
      author_fixture(%{
        name: "Elon Musk",
        username: "elon_musk",
        bio: "Technology entrepreneur"
      })

    conn = log_in_user(conn, context.creator)
    {:ok, view, html} = live(conn, ~p"/reconsider/new")

    assert html =~ "People from the article/video viewers may delegate to (optional)"

    view
    |> element("#delegate-search")
    |> render_change(%{"delegate_search" => "elon"})

    assert has_element?(view, "#delegate-results button:first-child", "Elon Musk")
    assert has_element?(view, "#delegate-result-#{elon.id}")

    assert has_element?(
             view,
             "#delegate-search[aria-activedescendant='delegate-result-#{elon.id}']"
           )

    view
    |> element("#delegate-search")
    |> render_keydown(%{"key" => "ArrowDown"})

    refute has_element?(
             view,
             "#delegate-search[aria-activedescendant='delegate-result-#{elon.id}']"
           )

    view
    |> element("#delegate-search")
    |> render_keydown(%{"key" => "ArrowUp"})

    assert has_element?(
             view,
             "#delegate-search[aria-activedescendant='delegate-result-#{elon.id}']"
           )

    view
    |> element("#delegate-search")
    |> render_keydown(%{"key" => "Enter"})

    assert_push_event(view, "clear-autocomplete", %{id: "delegate-search"})
    assert has_element?(view, "#selected-delegate-#{elon.id}")
    refute has_element?(view, "#delegate-results")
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
