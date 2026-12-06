# Working agreements

## Validation

- After changing code, run `./scripts/test_all.sh` from the repository root before committing or pushing.
- This script runs dependency auditing, `mix format`, compilation, asset builds, `mix credo --strict`, tests with coverage, security scanning, TypeScript checks, and Playwright E2E tests.
- Follow the browser test setup in `README.md` for prerequisites. Playwright starts its own server on port `4003` and resets the dedicated `you_congress_e2e` database.
- The script stops at the first failure. Fix failures and rerun it; do not treat an interrupted run as a passing full suite. If blocked, report the failure and which checks were not reached.
