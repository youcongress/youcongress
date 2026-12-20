#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export MIX_ENV=test

mix hex.audit
mix format
mix compile --warnings-as-errors
mix assets.build
mix credo --strict
./scripts/test_exunit.sh
mix sobelow --config
npm run test:e2e:types
npm run test:e2e
