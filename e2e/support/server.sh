#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../.."
export MIX_ENV=test PLAYWRIGHT=1
unset PHX_SERVER
mix ecto.create --quiet
mix ecto.migrate --quiet
mix assets.build
exec mix run --no-halt e2e/support/server.exs
