#!/usr/bin/env bash
# Concurrent writers share one cache: no record is lost, a click never waits for
# a probe, and a killed refresh keeps what it already read. No network.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin/ai-usage"
TMP="$(mktemp -d)"
trap 'touch "$TMP/release"; wait; rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

export HOME="$TMP/home"
export AI_USAGE_CACHE="$TMP/cache/status.json"
export AI_USAGE_SELECTED="$TMP/selected"
export AI_USAGE_WAYBAR_CONFIG="$TMP/waybar-absent.jsonc"
export AI_USAGE_OMP_BIN="$TMP/fake-omp"
export FAKE_DIR="$TMP"
unset AI_USAGE_PROVIDERS AI_USAGE_PROVIDERS_FILE
# `cycle` and `select` signal every process named waybar. The CLI puts
# ~/.local/bin first on its PATH, so this stub hides the desktop's real one.
mkdir -p "$HOME/.local/bin"
printf '#!/bin/sh\nexit 1\n' >"$HOME/.local/bin/pgrep"
chmod +x "$HOME/.local/bin/pgrep"

# One 40% report per provider. The provider named in $SLOW announces itself and
# answers only once $FAKE_DIR/release exists.
cat >"$AI_USAGE_OMP_BIN" <<'SH'
#!/usr/bin/env bash
provider="$3"
if [[ "$provider" == "${SLOW:-}" ]]; then
  touch "$FAKE_DIR/started"
  for _ in $(seq 1 300); do
    [[ -e "$FAKE_DIR/release" ]] && break
    sleep 0.05
  done
fi
case "$provider" in
  openai-codex) id=openai-codex:primary ;;
  minimax-code) id=general:7d ;;
esac
printf '{"reports":[{"provider":"%s","fetchedAt":1790233200000,"limits":[{"id":"%s","window":{"id":"weekly","resetsAt":1790793600000},"amount":{"usedFraction":0.4}}]}],"accountsWithoutUsage":[],"disabledCredentials":[]}\n' "$provider" "$id"
SH
chmod +x "$AI_USAGE_OMP_BIN"

wait_started() {
  for _ in $(seq 1 200); do
    [[ -e "$TMP/started" ]] && return
    sleep 0.05
  done
  fail "slow probe never started"
}

cached() {
  python3 -c 'import json, sys; print(" ".join(sorted(json.load(open(sys.argv[1]))["providers"])))' "$AI_USAGE_CACHE"
}

# --- 1: a fast probe lands while a slow one is in flight ----------------------

SLOW=openai-codex "$BIN" probe codex >/dev/null &
slow=$!
wait_started
"$BIN" probe minimax >/dev/null
[[ "$(cached)" == minimax ]] || fail "fast probe did not land first: $(cached)"
timeout 5 "$BIN" select minimax >/dev/null || fail "select waited for a running probe"
touch "$TMP/release"
wait "$slow"
[[ "$(cached)" == "codex minimax" ]] || fail "slow probe dropped a record: $(cached)"
[[ "$(cat "$AI_USAGE_SELECTED")" == minimax ]] || fail "slow probe reverted the selection"

# --- 2: many writers at once ---------------------------------------------------

for round in 1 2 3; do
  rm -f "$AI_USAGE_CACHE"
  pids=()
  for pid in codex minimax codex minimax; do
    "$BIN" probe "$pid" >/dev/null &
    pids+=($!)
    "$BIN" select "$pid" >/dev/null &
    pids+=($!)
  done
  for pid in "${pids[@]}"; do
    wait "$pid" || fail "round $round: a writer exited $?"
  done
  [[ "$(cached)" == "codex minimax" ]] || fail "round $round lost a record: $(cached)"
done
"$BIN" validate >/dev/null || fail "cache failed validation after concurrent writes"
[[ "$(stat -c %a "$AI_USAGE_CACHE.lock")" == 600 ]] || fail "lock file is not 0600"

# --- 3: a writer waits for the lock instead of overwriting under it -----------

"$BIN" select codex >/dev/null
python3 - "$AI_USAGE_CACHE" "$BIN" <<'PY'
import fcntl
import json
import subprocess
import sys
import time

cache, binary = sys.argv[1:]
with open(cache + ".lock", "w") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    writer = subprocess.Popen([binary, "cycle"], stdout=subprocess.DEVNULL)
    time.sleep(0.5)
    assert writer.poll() is None, "cycle wrote while another process held the lock"
assert writer.wait(timeout=10) == 0
assert json.load(open(cache))["selected"] == "minimax"
PY

# --- 4: a killed refresh keeps the providers it already read ------------------

rm -f "$AI_USAGE_CACHE" "$TMP/started" "$TMP/release"
AI_USAGE_PROVIDERS="codex minimax" SLOW=minimax-code "$BIN" refresh >/dev/null &
refresh=$!
wait_started
kill -KILL "$refresh"
wait "$refresh" 2>/dev/null || true
[[ "$(cached)" == codex ]] || fail "killed refresh lost its first reading: $(cached)"

echo CACHE_LOCK_OK
