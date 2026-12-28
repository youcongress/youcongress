import Config

# Only in tests, remove the complexity from the password hashing algorithm
config :bcrypt_elixir, :log_rounds, 1

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :you_congress, YouCongress.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "you_congress_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: 10

if coverage_dir = System.get_env("YOUCONGRESS_COVERAGE_DIR") do
  config :ex_unit,
    failures_manifest_path:
      Path.join(coverage_dir, "failures-#{System.get_env("MIX_TEST_PARTITION")}")
end

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :you_congress, YouCongressWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "y4ccTkzKw/MFuGN1bTNJiWtId10kouKRTM/B0AQ5uFFcVEaAJmF8WnSUJgMrp7YL",
  server: false

# In test we don't send emails.
config :you_congress, YouCongress.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters.
config :swoosh, :api_client, false

# Print only errors during test (suppress warnings from intentional test error paths)
config :logger, level: :error

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

config :you_congress, Oban, testing: :inline

config :you_congress, amplitude_api_key: nil

config :you_congress, :hall_classifier, YouCongress.Halls.ClassificationFake
config :you_congress, :embeddings_implementation, YouCongress.Embeddings.Fake
config :you_congress, :quotator_implementation, YouCongress.Opinions.Quotes.QuotatorFake

config :you_congress,
       :fresh_quote_finder_implementation,
       YouCongress.Opinions.Quotes.FreshQuoteFinderFake

config :you_congress, :title_rewording_implementation, YouCongress.Statements.TitleRewordingFake

config :you_congress,
       :author_country_inference_implementation,
       YouCongress.Authors.CountryInferenceFake

config :you_congress, :quote_verifier_implementation, YouCongress.Verifications.VerifierFake

config :you_congress, :quote_synthesis_implementation, YouCongress.Statements.SynthesisFake

config :you_congress, :wikidata_implementation, YouCongress.Wikidata.WikidataFake

config :you_congress,
       :quote_statement_matcher_implementation,
       YouCongress.Verifications.QuoteStatementMatcherFake

# Disable the MCP session store during tests to avoid runtime warnings.
config :anubis_mcp, :session_store, enabled: false

# Disable Cloudflare Turnstile verification in tests
config :you_congress, :turnstile_enabled, false

# Keep X login enabled in tests to cover the OAuth code paths
config :you_congress, :feature_flags, %{log_in_with_x: true}

# Playwright runs a real HTTP server with its own disposable database. Keep all
# test fakes (including Turnstile and external AI services) enabled.
if System.get_env("PLAYWRIGHT") == "1" do
  # Concurrent LiveViews share a disposable database. Sandbox auto mode
  # would reserve a connection for each socket until it disconnects.
  config :you_congress, YouCongress.Repo,
    database: "you_congress_e2e",
    pool: DBConnection.ConnectionPool

  config :you_congress, YouCongressWeb.Endpoint,
    http: [ip: {127, 0, 0, 1}, port: 4003],
    url: [host: "127.0.0.1", port: 4003],
    server: false

  config :you_congress, YouCongress.Mailer, adapter: YouCongress.E2E.MailAdapter
end
