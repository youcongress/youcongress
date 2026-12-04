# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :you_congress,
  ecto_repos: [YouCongress.Repo]

config :you_congress, YouCongress.Repo, types: YouCongress.PostgrexTypes

# Configures the endpoint
config :you_congress, YouCongressWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  url: [host: "localhost"],
  render_errors: [
    formats: [html: YouCongressWeb.ErrorHTML, json: YouCongressWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: YouCongress.PubSub,
  live_view: [signing_salt: "cWg2+46f"]

# Configures the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :you_congress, YouCongress.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.28.2",
  default: [
    args:
      ~w(js/app.js js/sim.js --bundle --target=es2017 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => Path.expand("../deps", __DIR__)}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "3.4.19",
  default: [
    args: ~w(
      --config=tailwind.config.js
      --input=css/app.css
      --output=../priv/static/assets/app.css
    ),
    cd: Path.expand("../assets", __DIR__)
  ]

# Configures Elixir's Logger
config :logger, :console,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# Votes, Council selections, support messages and credentials must not be copied
# into request/event parameter logs or third-party diagnostic samples.
config :phoenix, :filter_parameters, {:keep, []}

config :appsignal, :config,
  send_params: false,
  send_session_data: false,
  request_headers: []

oban_plugins =
  [
    # 7 days = 604,800 seconds
    {Oban.Plugins.Pruner, max_age: 604_800},
    Oban.Plugins.Lifeline
  ]

oban_plugins =
  if config_env() == :prod do
    [
      {Oban.Plugins.Cron,
       crontab: [
         {"0 6 * * *", YouCongress.Workers.TrustDailyWorker},
         {"17 3 * * *", YouCongress.Workers.RateLimitPrunerWorker},
         {"27 3 * * *", YouCongress.Workers.PendingRegistrationActionPrunerWorker}
       ]}
      | oban_plugins
    ]
  else
    oban_plugins
  end

config :you_congress, Oban,
  repo: YouCongress.Repo,
  plugins: oban_plugins,
  queues: [
    default: 10,
    mailers: 5,
    amplitude: 5,
    verification: 3,
    verification_polling: 5,
    wikidata: 3
  ]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
