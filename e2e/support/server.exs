# Start the endpoint only after the disposable database and fixtures are ready.
alias YouCongress.{AccountsFixtures, AuthorsFixtures, Repo, StatementsFixtures, VotesFixtures}

unless Mix.env() == :test and System.get_env("PLAYWRIGHT") == "1" and
         Repo.config()[:database] == "you_congress_e2e" do
  raise "Playwright setup may only reset you_congress_e2e in MIX_ENV=test"
end

Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)

%{rows: tables} =
  Repo.query!(
    "SELECT tablename FROM pg_tables WHERE schemaname = 'public' AND tablename != 'schema_migrations'"
  )

quoted_tables =
  Enum.map_join(tables, ", ", fn [name] -> ~s("#{String.replace(name, "\"", "\"\"")}") end)

Repo.query!("TRUNCATE TABLE #{quoted_tables} RESTART IDENTITY CASCADE")
File.rm_rf!("tmp/playwright")
File.mkdir_p!("tmp/playwright/mailbox")

# Restore the default Council halls created by migrations before parallel requests.
YouCongress.Councils.default_lists()

password = "playwright-password-123"

user =
  AccountsFixtures.user_fixture(%{email: "login@example.test", password: password}, %{
    name: "E2E Member",
    username: "e2emember"
  })

creator =
  AccountsFixtures.user_fixture(%{email: "creator@example.test", password: password}, %{
    name: "E2E Creator",
    username: "e2ecreator"
  })

admin =
  AccountsFixtures.admin_fixture(%{email: "admin@example.test", password: password}, %{
    name: "E2E Admin",
    username: "e2eadmin"
  })

for account <- [user, creator, admin] do
  account |> YouCongress.Accounts.User.password_changeset(%{password: password}) |> Repo.update!()
end

{:ok, creator} = YouCongress.Accounts.update_role(creator, "creator")

statement =
  StatementsFixtures.statement_fixture(%{
    title: "Cities should plant more trees on public streets"
  })

private_vote_statement =
  StatementsFixtures.statement_fixture(%{
    title: "Cities should offer free transit on weekends"
  })

person =
  AuthorsFixtures.author_fixture(%{
    name: "E2E Council Expert",
    bio: "Studies urban trees and public policy"
  })

VotesFixtures.public_vote_fixture(%{
  author_id: person.id,
  statement_id: statement.id,
  answer: :for
})

{:ok, reconsideration} =
  YouCongress.Reconsiderations.create_reconsideration(
    creator,
    %{
      "title" => "Rethinking urban trees",
      "content_url" => "https://example.com/urban-trees",
      "content_type" => "article"
    },
    [statement.id],
    [person.id]
  )

File.write!(
  "tmp/playwright/fixtures.json",
  Jason.encode!(%{
    email: user.email,
    creatorEmail: creator.email,
    adminEmail: admin.email,
    password: password,
    statement: %{id: statement.id, title: statement.title, path: "/p/#{statement.slug}"},
    privateVoteStatementPath: "/p/#{private_vote_statement.slug}",
    person: %{id: person.id, name: person.name, path: "/a/#{person.id}"},
    reconsiderPath: "/@e2ecreator/r/#{reconsideration.slug}"
  })
)

# Restart just the endpoint with HTTP enabled. Readiness means seeding has finished.
Supervisor.terminate_child(YouCongress.Supervisor, YouCongressWeb.Endpoint)
config = Application.fetch_env!(:you_congress, YouCongressWeb.Endpoint)
Application.put_env(:you_congress, YouCongressWeb.Endpoint, Keyword.put(config, :server, true))
{:ok, _} = Supervisor.restart_child(YouCongress.Supervisor, YouCongressWeb.Endpoint)
