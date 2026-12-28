defmodule YouCongressWeb.Router do
  use YouCongressWeb, :router

  import Oban.Web.Router
  import YouCongressWeb.UserAuth

  # ContentSecurityPolicy sets a per-request nonce policy, verified by browser/header tests.
  # sobelow_skip ["Config.CSP"]
  pipeline :browser do
    plug(:accepts, ["html", "xml"])
    plug(:fetch_session)
    plug(YouCongressWeb.Plugs.AnalyticsConsent)
    plug(:fetch_live_flash)
    plug(:put_root_layout, html: {YouCongressWeb.Layouts, :root})
    plug(:protect_from_forgery)
    plug(:put_secure_browser_headers, %{"x-frame-options" => "SAMEORIGIN"})
    plug(YouCongressWeb.Plugs.ContentSecurityPolicy)
    plug(:fetch_current_user)
    plug(:reject_blocked_user)
    plug(:require_adult_confirmation)
    plug(:redirect_to_user_registration_if_email_unconfirmed)
  end

  pipeline :mcp do
    plug(:accepts, ["json"])
    plug(:fetch_query_params)
    plug(YouCongressWeb.Plugs.MCPSessionPlug)
    plug(YouCongressWeb.Plugs.MCPClusterGuard)
  end

  # Public feed readers and image clients do not need the HTML browser pipeline.
  scope "/", YouCongressWeb do
    get("/@:username/rss", AuthorFeedController, :show)
    get("/x/:twitter_username/rss", AuthorFeedController, :show)
    get("/a/:id/rss", AuthorFeedController, :show)
    get("/h/:hall/rss", QuoteFeedController, :hall)
    get("/p/:slug/rss", QuoteFeedController, :statement)
    get("/statements/rss", StatementFeedController, :index)
    post("/reconsider/anonymous", GuestResponseController, :submit)
    get("/reconsider/:slug/thumbnail", ReconsiderController, :thumbnail)
  end

  scope "/", YouCongressWeb do
    pipe_through(:browser)

    live("/trust/recommendations", TrustLive.Index, :recommendations)
    # Prevent the retired URL from matching the legacy /trust/:scope route.
    get("/trust/updates", TrustController, :removed)
    get("/trust/unsubscribe/:token", TrustController, :unsubscribe)
    get("/communities", TrustController, :simplified)
    get("/communities/:id", TrustController, :simplified)
    live("/a/:author_id/recommendations", TrustLive.Index, :recommendations)
    live("/council", TrustLive.Council, :edit)
    get("/a/:author_id/council", TrustController, :public_lists)
    live("/lists", TrustLive.PeopleLists, :index)
    live("/lists/new", TrustLive.PeopleLists, :new)
    live("/lists/:id/edit", TrustLive.PeopleLists, :edit)
    get("/lists/:id", PeopleListController, :legacy)
    live("/@:username/lists/:slug", TrustLive.PeopleLists, :show)
    live("/a/:author_id/lists/:slug", TrustLive.PeopleLists, :show)
    live("/a/:author_id/lists", TrustLive.PeopleLists, :index)
    live("/@:username/lists", TrustLive.PeopleLists, :index)
    live("/a/:id/trust", AuthorLive.Trust, :show)
    live("/@:username/trust", AuthorLive.Trust, :show)
    get("/trust/people/:id", TrustController, :person)
    get("/sim", SimController, :index)
    get("/home", PageController, :redirect_to_home)
    live("/explore", StatementLive.Index, :index)
    live("/p/:slug", StatementLive.Show, :show)
    get("/p/:slug/quotes.csv", StatementController, :quotes_csv)
    live("/a/:id", AuthorLive.Show, :show)
    live("/x/:twitter_username", AuthorLive.Show, :show)
    live("/h/:hall", StatementLive.Index, :index)
    live("/c/:id", OpinionLive.Show, :show)
    get("/dataset", PageController, :dataset)
    get("/dataset.csv", StatementController, :all_quotes_csv)
    get("/fact-checker", PageController, :redirect_to_fact_checker)
    live("/verifications", VerificationLive.Index, :index)
    live("/contact", ContactLive, :new)
    live("/reconsider", ReconsiderLive.Landing, :index)
    live("/moloch", MolochLive, :index)

    get("/terms", PageController, :terms)
    get("/privacy-policy", PageController, :privacy_policy)
    get("/sitemap.xml", PageController, :sitemap)
    get("/llms.txt", PageController, :llms_txt)
    get("/status/24h", PageController, :status_24h)

    get("/waiting_list", PageController, :waiting_list)
    get("/about", PageController, :about)
    get("/theory-of-change", PageController, :theory_of_change)

    get(
      "/future-of-life-foundation-epistack-award",
      PageController,
      :future_of_life_foundation_award
    )

    get("/faq", PageController, :faq)
    get("/mcp-tools", PageController, :mcp_tools)
    get("/mcp/claude", PageController, :mcp_claude)
    get("/mcp/chatgpt", PageController, :mcp_chatgpt)
    get("/email-login-waiting-list", PageController, :email_login_waiting_list)
    get("/email-login-waiting-list/thanks", PageController, :email_login_waiting_list_thanks)
    live("/sign_up", UserRegistrationLive, :new)
    live("/subscribe", NewsletterLive, :new)
    live("/newsletter/confirm/:token", NewsletterConfirmationLive, :show)
    live("/reset_password/:token", ResetPasswordTokenLive, :edit)

    # Legacy redirection from /v/:slug to /p/:slug
    get("/v/:slug", StatementController, :redirect_to_p)
  end

  scope "/" do
    pipe_through(:mcp)

    forward "/mcp", Anubis.Server.Transport.StreamableHTTP.Plug, server: YouCongressWeb.MCPServer
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser, :require_admin_user])

    get("/trust/compare", TrustController, :simplified)
    get("/trust/snapshots/:id/export.csv", TrustController, :export)
    get("/trust/:scope/export.csv", TrustController, :export)

    live_session :admin,
      on_mount: [{YouCongressWeb.UserAuth, :ensure_admin}] do
      live("/trust", TrustLive.List, :index)
      live("/trust/metrics", TrustLive.Index, :metrics)
      live("/trust/snapshots/:id", TrustLive.Index, :snapshot)
      live("/trust/:scope", TrustLive.List, :index)

      live("/p/new", StatementLive.Index, :new)
      live("/p/:slug/edit", StatementLive.Show, :edit)
      live("/p/:slug/show/edit", StatementLive.Show, :edit)

      live("/groups/new", GroupLive.New, :new)

      live("/authors", AuthorLive.Index, :index)
      live("/authors/new", AuthorLive.Index, :new)
      live("/authors/:id/edit", AuthorLive.Show, :edit)
      live("/authors/:id/show/edit", AuthorLive.Show, :edit)
    end
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser, :require_admin_or_moderator_user])

    live("/verifications/pending", QuoteReviewLive.Index, :index)
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser, :require_authenticated_user])

    live_session :reconsider_management,
      on_mount: [{YouCongressWeb.UserAuth, :ensure_authenticated}] do
      live("/reconsider/list", ReconsiderLive.Index, :index)
    end

    live("/welcome", WelcomeLive.Index, :index)
    live("/p/:slug/add-quote", StatementLive.AddQuote, :add_quote)

    live("/settings", SettingsLive, :settings)
    get("/settings/account-data.json", PrivacyController, :export)
    get("/account/voting", VotingConsentController, :show)
    post("/account/voting", VotingConsentController, :accept)
    post("/account/voting/withdraw", VotingConsentController, :withdraw)
    get("/account/age", EligibilityController, :show)
    post("/account/age", EligibilityController, :confirm)
    live("/landing", HomeLive.Index, :index)
    get("/account-completion/phone", AccountCompletionController, :phone)
    post("/account-completion/dismiss-phone", AccountCompletionController, :dismiss_phone)

    post(
      "/account-completion/dismiss-newsletter",
      AccountCompletionController,
      :dismiss_newsletter
    )

    post("/account-completion/newsletter", AccountCompletionController, :subscribe)
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser, :require_authenticated_user_or_sign_up])

    live("/reconsider/new", ReconsiderLive.New, :new)
  end

  # Other scopes may use custom stacks.
  # scope "/api", YouCongressWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:you_congress, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through(:browser)

      live_dashboard("/dashboard",
        metrics: YouCongressWeb.Telemetry,
        csp_nonce_assign_key: :csp_nonce
      )

      forward("/mailbox", Plug.Swoosh.MailboxPreview)
    end
  end

  scope "/" do
    pipe_through([:browser, :require_admin_user])

    oban_dashboard("/oban", csp_nonce_assign_key: :csp_nonce)
  end

  ## Authentication routes

  # OAuth routes
  scope "/auth", YouCongressWeb do
    pipe_through([:browser])

    get("/x", XAuthController, :request)
    get("/x/callback", XAuthController, :callback)
    get("/google", GoogleAuthController, :request)
    get("/google/callback", GoogleAuthController, :callback)
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser])

    get("/reconsider/:slug", ReconsiderController, :redirect_to_creator)
    live("/", LatestLive.Index, :index)
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser, YouCongressWeb.Plugs.ReconsiderSession])

    live_session :reconsider do
      live("/@:username/r/:slug", ReconsiderLive.Show, :show)
    end
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser, :redirect_if_user_is_authenticated])

    live_session :redirect_if_user_is_authenticated,
      on_mount: [{YouCongressWeb.UserAuth, :redirect_if_user_is_authenticated}] do
      live("/log_in", UserLoginLive, :new)
      live("/log_in/magic-link/:token", MagicLinkLive, :confirm)
    end

    post("/log_in", UserSessionController, :create)
    post("/log_in/magic-link", UserSessionController, :request_magic_link)
    post("/log_in/magic-link/:token", UserSessionController, :confirm_magic_link)
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser, :fetch_current_user, :redirect_if_user_is_authenticated])

    live("/reset_password", ResetPasswordLive, :new)
  end

  scope "/", YouCongressWeb do
    pipe_through([:browser])

    delete("/log_out", UserSessionController, :delete)
    post("/users/live_login", UserSessionController, :live_login)
    get("/users/confirm/:token", UserConfirmationController, :confirm)

    live_session :current_user,
      on_mount: [{YouCongressWeb.UserAuth, :mount_current_user}] do
    end
  end

  scope "/", YouCongressWeb do
    pipe_through(:browser)

    live("/groups/:slug", GroupLive.Show, :show)
    live("/@:username", AuthorLive.Show, :show)
  end
end
