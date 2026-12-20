#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."
export MIX_ENV=test

partitions="${EXUNIT_PARTITIONS:-1}"
if [[ ! "$partitions" =~ ^[1-9][0-9]*$ ]]; then
  echo "EXUNIT_PARTITIONS must be a positive integer." >&2
  exit 2
fi

if [[ "$partitions" == 1 ]]; then
  exec mix test --cover
fi

# Give each run its own coverage files and each partition its own database.
mkdir -p cover
YOUCONGRESS_COVERAGE_DIR=$(mktemp -d "$PWD/cover/parallel.XXXXXX")
export YOUCONGRESS_COVERAGE_DIR
echo "ExUnit logs and coverage: $YOUCONGRESS_COVERAGE_DIR"

mix compile
schedulers=$(elixir -e 'IO.write(System.schedulers_online())')
schedulers=$((schedulers / partitions))
if (( schedulers < 1 )); then schedulers=1; fi

pids=()
trap 'for pid in $(jobs -pr); do kill "$pid" 2>/dev/null || true; done; wait; exit 130' INT TERM
for ((partition = 1; partition <= partitions; partition++)); do
  MIX_TEST_PARTITION="$partition" ERL_FLAGS="${ERL_FLAGS:+$ERL_FLAGS }+S $schedulers:$schedulers" \
    mix test --no-compile --partitions "$partitions" --cover \
    > "$YOUCONGRESS_COVERAGE_DIR/test-$partition.log" 2>&1 &
  pids+=("$!")
done

status=0
for index in "${!pids[@]}"; do
  partition=$((index + 1))
  log="$YOUCONGRESS_COVERAGE_DIR/test-$partition.log"
  if wait "${pids[index]}"; then
    echo "ExUnit partition $partition of $partitions"
    awk '/^Finished in |^Result:/' "$log"
    if [[ ! -s "$YOUCONGRESS_COVERAGE_DIR/$partition.coverdata" ]]; then
      echo "ExUnit partition $partition did not export coverage. Full log: $log" >&2
      status=1
    fi
  else
    status=$?
    echo "ExUnit partition $partition failed. Full log: $log" >&2
    tail -n 60 "$log" >&2
  fi
done

if (( status != 0 )); then exit "$status"; fi

exec mix test.coverage
