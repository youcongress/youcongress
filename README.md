# YouCongress

[YouCongress.org](https://youcongress.org) is a non-profit, open-source platform for sourced quotes, policy proposals, and claims, with an initial focus on AI governance. Its participation layer supports direct voting and optional delegation through a private Council.

## Sourced knowledge

Records preserve the quotation, author, source, date, and links to relevant proposals or claims. Each link has a stance (For, Abstain/unclear, or Against), with separate verification histories for source fidelity, relevance, and stance. Automated verification is not independent human validation; quote and vote counts are not measures of truth or representative public opinion.

- [Download the CSV dataset](https://youcongress.org/dataset.csv).
- [Use the public MCP endpoint](https://youcongress.org/mcp) with the [tool documentation](https://youcongress.org/mcp-tools). Scoped API keys enable authenticated contributions.
- See the [agent workflow guide](agents-workflows/README.md) for ingestion and verification details.

## My Council

At `/council`, choose people lists for particular halls or for All statements. Lists are checked in your saved order, skipping halls that do not match the proposal or claim. The first applicable list with more For than Against, or more Against than For, decides your delegated vote. Abstentions and missing positions do not count; ties move to the next list. Your direct vote always takes priority, and delegation does not follow chains.

People lists can be private or public. You can use your own lists or follow someone else's public list; membership changes refresh dependent Council votes. Council assignments stay private even when the selected list is public. Public lists have shareable URLs such as `/@username/lists/<slug>`. Trust 30 rankings remain admin-only while participation grows.

## Run locally

Install Elixir/Erlang and PostgreSQL, then:

```bash
mix deps.get
mix ecto.setup
mix phx.server
```

Open [localhost:4000](http://localhost:4000). Setup creates sample data and a development admin account: `admin@youcongress.org` / `admin:1234`.

For port 4006, run `PORT=4006 mix phx.server`. Run migrations before starting a release; Council data migrations may queue background vote refreshes.

## Contribute

- Run `mix check` for formatting, compilation, assets, linting, tests, and security scanning.
- Run `mix precommit` before committing; it also audits dependencies and checks test coverage. `mix ci` runs the same checks. These commands use the test database; dependency auditing needs network access and Hex 2.5.1 or newer.
- Run `./scripts/test_all.sh` for dependency auditing, automatic formatting, compilation, asset builds, strict Credo checks, tests with coverage, security scanning, TypeScript checks, and browser tests. Install the browser test dependencies below first; the script stops at the first failed check.
- Run `EXUNIT_PARTITIONS=4 ./scripts/test_all.sh` to run ExUnit in four parallel processes with separate test databases and one combined coverage check. Use `EXUNIT_PARTITIONS=4 ./scripts/test_exunit.sh` for ExUnit alone. Each parallel run prints the directory under `cover/` containing its logs and coverage report.
- Pick an [issue](https://github.com/youcongress/youcongress/issues), or email hector@youcongress.org to help validate quotes.

## Browser tests

The Playwright suite covers signup and email confirmation, password and magic-link login,
logout, password recovery, voting and consent withdrawal, Council delegation and direct-vote
overrides, Reconsider creation/responses, search, profile settings, and private/public people lists. Each flow
runs in desktop Chromium and an emulated mobile Chromium viewport.

With the normal Elixir dependencies installed, PostgreSQL running on `localhost:5432`
(`postgres` / `postgres`), and the `vector` extension available:

```bash
npm ci
npx playwright install --with-deps chromium
npm run test:e2e
```

Playwright owns a Phoenix test server on `127.0.0.1:4003`. Every run migrates and resets
**only `you_congress_e2e`**, seeds deterministic reference data, and captures delivered
emails under `tmp/playwright/mailbox`. Do not store anything valuable in that database.
Voting, Council, list, and profile tests create fresh accounts; each created Reconsider
page has a unique title. The development and ordinary ExUnit databases are separate.
External AI, CAPTCHA, and email delivery use test implementations; OAuth providers and
SMS delivery are outside this suite's scope.

Use `npm run test:e2e -- --project=chromium` for desktop only,
`npm run test:e2e:ui` for the interactive runner, and `npm run test:e2e:report` to inspect
the HTML report. Failed tests retain screenshots and traces. Configuration follows
[Playwright's web server integration](https://playwright.dev/docs/test-webserver).
Run `npm run test:e2e:types` to check the TypeScript helpers and specs.

GitHub Actions runs the suite on pull requests and before deploying `main` to Fly.
Reports and failure traces are uploaded as artifacts for seven days.

## License and credits

Code: [MIT](LICENSE). Structured annotations and metadata: [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/), with attribution to YouCongress. Third-party quotations and bios retain their original rights and source links.

Built by [Hector Perez Arenas](https://www.linkedin.com/in/hectorperezarenas/). Thanks to [AppSignal](https://www.appsignal.com) and [Rocket Validator](https://rocketvalidator.com).
