#!/usr/bin/env bash
# omp pass behavior: one isolated OMP probe, shared windows, hottest account,
# cache-only Waybar.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin/ai-usage"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

export HOME="$TMP/home"
export XDG_CACHE_HOME="$TMP/cache-home"
export XDG_CONFIG_HOME="$TMP/config-home"
export XDG_STATE_HOME="$TMP/state-home"
export AI_USAGE_CACHE="$TMP/status.json"
export AI_USAGE_SELECTED="$TMP/selected"
export AI_USAGE_OMP_BIN="$TMP/fake-omp"
export AI_USAGE_OMP_LOG="$TMP/omp.log"
export AI_USAGE_FALLBACK_LOG="$TMP/fallback.log"
export PATH="/usr/bin:/bin"
mkdir -p "$HOME/.local/bin"
printf 'omp-pass\n' >"$AI_USAGE_SELECTED"
# If the override is ignored, these sentinels fail closed instead of reaching a live CLI.
cat >"$HOME/.local/bin/omp" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$0 $*" >>"$AI_USAGE_FALLBACK_LOG"
exit 97
SH
cp "$HOME/.local/bin/omp" "$HOME/.local/bin/bl"
chmod +x "$HOME/.local/bin/omp" "$HOME/.local/bin/bl"

cat >"$AI_USAGE_OMP_BIN" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$AI_USAGE_OMP_LOG"
if [[ "${AI_USAGE_OMP_PASS_FAIL:-}" == 1 ]]; then
  printf '%s\n' 'synth-omp-pass-failure-stderr-secret' >&2
  printf '%s\n' 'synth-omp-pass-failure-stdout-secret'
  exit 42
fi
printf '%s\n' 'synth-omp-pass-stderr-secret' >&2
[[ "$#" == 4 ]]
[[ "$1" == usage ]]
[[ "$2" == --provider ]]
[[ "$3" == stencil ]]
[[ "$4" == --json ]]
if [[ "${AI_USAGE_OMP_PASS_PARTIAL:-}" == 1 ]]; then
  cat <<'JSON'
{
  "reports": [
    {
      "provider": "stencil",
      "fetchedAt": 4102444800000,
      "metadata": {"source": "synth-omp-pass-metadata-secret"},
      "limits": [
        {"id": "stencil:5h", "label": "synth-omp-pass-limit-label-secret", "window": {"id": "5h", "resetsAt": 4102448400000}, "amount": {"usedFraction": 0.53, "unit": "percent"}, "status": "ok"},
        {"id": "stencil:7d", "label": "synth-omp-pass-limit-label-secret", "window": {"id": "7d", "resetsAt": 4103049600000}, "amount": {"usedFraction": 0.11, "unit": "percent"}, "status": "ok"}
      ]
    },
    {
      "provider": "stencil",
      "fetchedAt": 4102444860000,
      "limits": []
    }
  ],
  "accountsWithoutUsage": [{"provider": "stencil", "type": "oauth"}],
  "disabledCredentials": [{"provider": "stencil", "reason": "synth-omp-pass-disabled-secret"}],
  "capacity": {
    "stencil": [
      {"window": "7d", "accounts": 2, "usedAccounts": 0.11, "remainingAccounts": 1.89},
      {"window": "5h", "accounts": 2, "usedAccounts": 0.53, "remainingAccounts": 1.47}
    ]
  }
}
JSON
  exit 0
fi
cat <<'JSON'
{
  "generatedAt": 4102444920000,
  "reports": [
    {
      "provider": "stencil",
      "fetchedAt": 4102444800000,
      "metadata": {
        "accountId": "synth-omp-pass-account-secret",
        "email": "synth-omp-pass-email-secret@example.com",
        "endpoint": "https://synth-omp-pass-endpoint-secret.example/v1/usage",
        "etag": "synth-omp-pass-metadata-etag-secret"
      },
      "etag": "synth-omp-pass-etag-secret",
      "resetCredits": {"availableCount": 1, "nextCreditId": "synth-omp-pass-reset-credit-secret"},
      "credits": {"remaining": 999, "total": 1000, "secret": "synth-omp-pass-credits-secret"},
      "limits": [
        {"id": "stencil:5h", "label": "synth-omp-pass-label-secret", "window": {"id": "5h", "resetsAt": 4102448400000}, "amount": {"used": 53, "limit": 100, "remaining": 47, "usedFraction": 0.53, "unit": "percent"}, "status": "ok"},
        {"id": "stencil:7d", "label": "synth-omp-pass-label-secret", "window": {"id": "7d", "resetsAt": 4103049600000}, "amount": {"used": 11, "limit": 100, "remaining": 89, "usedFraction": 0.11, "unit": "percent"}, "status": "ok"}
      ]
    },
    {
      "provider": "stencil",
      "fetchedAt": 4102444860000,
      "metadata": {
        "accountId": "synth-omp-pass-account-secret-2",
        "email": "synth-omp-pass-email-secret@example.com",
        "endpoint": "https://synth-omp-pass-endpoint-secret.example/v1/usage"
      },
      "limits": [
        {"id": "stencil:5h", "window": {"id": "5h", "resetsAt": 4102452000000}, "amount": {"usedFraction": 0.2}, "status": "ok"},
        {"id": "stencil:7d", "window": {"id": "7d", "resetsAt": 4103049600000}, "amount": {"usedFraction": 0.4}, "status": "ok"}
      ]
    }
  ],
  "accountsWithoutUsage": [],
  "disabledCredentials": [],
  "capacity": {
    "stencil": [
      {"window": "7d", "accounts": 2, "usedAccounts": 0.51, "remainingAccounts": 1.49, "metadata": {"private": "synth-omp-pass-capacity-secret"}},
      {"window": "5h", "accounts": 2, "usedAccounts": 0.73, "remainingAccounts": 1.27}
    ]
  }
}
JSON
SH
chmod +x "$AI_USAGE_OMP_BIN"

probe_output="$("$BIN" probe omp-pass 2>&1)"
[[ "$probe_output" == 'omp-pass ok weekly=25.5 session=36.5 special=53' ]] ||
  fail "probe summary: $probe_output"
[[ "$probe_output" != *synth-* ]] || fail "probe relayed secret-bearing OMP output"
[[ "$(wc -l <"$AI_USAGE_OMP_LOG")" == 1 ]] || fail "OMP was not invoked exactly once"
[[ ! -e "$AI_USAGE_FALLBACK_LOG" ]] || fail "probe ignored AI_USAGE_OMP_BIN or fell back to bl"
[[ "$(cat "$AI_USAGE_OMP_LOG")" == 'usage --provider stencil --json' ]] || fail "unexpected OMP command"

python3 - "$AI_USAGE_CACHE" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    cache = json.load(fh)
rec = cache["providers"]["omp-pass"]
assert rec["status"] == "ok", rec
assert rec["name"] == "omp pass" and rec["logo"] == "P", rec
assert rec["windows"] == [
    {"kind": "weekly", "label": "2-account weekly", "used_pct": 25.5, "resets_at": "2100-01-08T00:00:00Z"},
    {"kind": "session", "label": "2-account 5 Hour", "used_pct": 36.5, "resets_at": "2100-01-01T01:00:00Z"},
    {"kind": "special", "label": "Hottest account", "used_pct": 53, "resets_at": "2100-01-01T01:00:00Z"},
], rec["windows"]
assert rec["measured_at"] == "2100-01-01T00:00:00Z", rec
usage = rec["account_usage"]
assert [row.get("used_pct") for row in usage] == [53, 40], usage
assert [row.get("label") for row in usage] == ["5 Hour", "Weekly"], usage
assert [row.get("resets_at") for row in usage] == [
    "2100-01-01T01:00:00Z",
    "2100-01-08T00:00:00Z",
], usage
assert [row.get("fetched_at") for row in usage] == [
    "2100-01-01T00:00:00Z",
    "2100-01-01T00:01:00Z",
], usage
assert usage[0]["windows"] == {
    "weekly": {
        "label": "7d",
        "kind_label": "Weekly",
        "used_pct": 11,
        "resets_at": "2100-01-08T00:00:00Z",
    },
    "session": {
        "label": "5h",
        "kind_label": "5 Hour",
        "used_pct": 53,
        "resets_at": "2100-01-01T01:00:00Z",
    },
}, usage[0]
assert usage[1]["windows"] == {
    "weekly": {
        "label": "7d",
        "kind_label": "Weekly",
        "used_pct": 40,
        "resets_at": "2100-01-08T00:00:00Z",
    },
    "session": {
        "label": "5h",
        "kind_label": "5 Hour",
        "used_pct": 20,
        "resets_at": "2100-01-01T02:00:00Z",
    },
}, usage[1]
assert rec["snapshot"] == {
    "reports": 2,
    "accounts_without_usage": 0,
    "disabled_credentials": 0,
}, rec["snapshot"]
assert "reason" not in rec, rec
encoded = json.dumps(cache, sort_keys=True)
for forbidden in (
    "synth-omp-pass-account-secret",
    "synth-omp-pass-email-secret",
    "synth-omp-pass-endpoint-secret",
    "synth-omp-pass-metadata-etag-secret",
    "synth-omp-pass-etag-secret",
    "synth-omp-pass-reset-credit-secret",
    "synth-omp-pass-credits-secret",
    "synth-omp-pass-capacity-secret",
    "synth-omp-pass-label-secret",
    "synth-omp-pass-stderr-secret",
    "synth-omp-pass-failure",
):
    assert forbidden not in encoded, forbidden
PY

# Rendering must consume only the cache. Any second OMP invocation is a failure.
waybar_json="$("$BIN" waybar 2>&1)"
[[ "$(wc -l <"$AI_USAGE_OMP_LOG")" == 1 ]] || fail "Waybar rendering invoked OMP"

python3 - "$waybar_json" "$BIN" <<'PY'
import importlib.machinery
import importlib.util
import json
import re
import sys
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

loader = importlib.machinery.SourceFileLoader("ai_usage", sys.argv[2])
spec = importlib.util.spec_from_loader("ai_usage", loader)
mod = importlib.util.module_from_spec(spec)
loader.exec_module(mod)

payload = json.loads(sys.argv[1])
assert payload["alt"] == "omp-pass", payload
assert payload["text"] == f"P {mod.meter(25.5)} {mod.meter(53)}", payload["text"]
classes = payload["class"]
assert "ok" in classes, classes
assert "critical" not in classes and "warn" not in classes, classes
tooltip = payload["tooltip"]
ET.fromstring(f"<t>{tooltip}</t>")
plain = re.sub(r"<[^>]+>", "", tooltip).replace("━", "")


def row(prefix):
    return next(line.split() for line in plain.splitlines() if line.startswith(prefix))


# Averages render as whole percents: 25.5 -> 26%, 36.5 -> 37%.
assert "26%" in row("Weekly "), plain
assert "37%" in row("5 Hour "), plain
assert "53%" in row("Hottest account "), plain
# Each account row shows the window that binds it.
assert row(" 1 ")[1:4] == ["53%", "5", "Hour"], plain
assert row(" 2 ")[1:3] == ["40%", "Weekly"], plain
# The weekly window resets at 2100-01-08T00:00:00Z; the countdown must be
# computed, never pinned, or the assertion drifts with the calendar.
days = int((datetime(2100, 1, 8, tzinfo=timezone.utc) - datetime.now(timezone.utc)).total_seconds() // 86400)
assert f"in {days}d" in " ".join(row("Weekly ")), plain
for forbidden in (
    "synth-omp-pass",
    "synth-omp-pass-endpoint-secret.example",
):
    assert forbidden not in sys.argv[1], forbidden
PY

export AI_USAGE_OMP_PASS_FAIL=1
rc=0
failure_output="$("$BIN" probe omp-pass 2>&1)" || rc=$?
[[ "$rc" == 3 ]] || fail "failed probe exited $rc, want 3"
[[ "$failure_output" == *'omp-pass unknown exit_42'* ]] || fail "failed OMP probe hid its bounded error"
[[ "$failure_output" != *synth-* ]] || fail "failed OMP probe relayed child output"
[[ "$(wc -l <"$AI_USAGE_OMP_LOG")" == 2 ]] || fail "failed probe invoked OMP more than once"

retained_waybar="$("$BIN" waybar 2>&1)"
[[ "$(wc -l <"$AI_USAGE_OMP_LOG")" == 2 ]] || fail "Waybar invoked OMP after a retained error"
python3 - "$AI_USAGE_CACHE" "$retained_waybar" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    rec = json.load(fh)["providers"]["omp-pass"]
assert rec["status"] == "ok", rec
assert rec["last_error"] == "exit_42", rec
assert rec["windows"][0]["used_pct"] == 25.5, rec["windows"]
waybar = json.loads(sys.argv[2])
assert "last error: exit_42" in waybar["tooltip"], waybar
assert "synth-omp-pass" not in json.dumps(waybar), waybar
PY

unset AI_USAGE_OMP_PASS_FAIL
export AI_USAGE_OMP_PASS_PARTIAL=1
partial_output="$("$BIN" probe omp-pass 2>&1)"
[[ "$partial_output" == *'omp-pass ok partial_usage'* ]] || fail "partial OMP probe lost its usable averages"
[[ "$(wc -l <"$AI_USAGE_OMP_LOG")" == 3 ]] || fail "partial probe invoked OMP more than once"
partial_waybar="$("$BIN" waybar 2>&1)"
[[ "$(wc -l <"$AI_USAGE_OMP_LOG")" == 3 ]] || fail "cache consumers invoked OMP for partial data"
python3 - "$AI_USAGE_CACHE" "$partial_waybar" <<'PY'
import json
import re
import sys

with open(sys.argv[1], encoding="utf-8") as fh:
    rec = json.load(fh)["providers"]["omp-pass"]
assert rec["status"] == "ok", rec
assert rec["reason"] == "partial_usage", rec
assert "measured_at" not in rec, rec
assert rec["windows"] == [
    {"kind": "weekly", "label": "1-account weekly", "used_pct": 11, "resets_at": "2100-01-08T00:00:00Z"},
    {"kind": "session", "label": "1-account 5 Hour", "used_pct": 53, "resets_at": "2100-01-01T01:00:00Z"},
    {"kind": "special", "label": "Hottest account"},
], rec["windows"]
assert rec["snapshot"] == {
    "reports": 2,
    "accounts_without_usage": 1,
    "disabled_credentials": 1,
}, rec["snapshot"]
assert [row.get("used_pct") for row in rec["account_usage"]] == [53, None], rec["account_usage"]
assert rec["account_usage"][1] == {"fetched_at": "2100-01-01T00:01:00Z"}, rec["account_usage"][1]
waybar = json.loads(sys.argv[2])
assert "partial_usage" in waybar["tooltip"], waybar
plain = re.sub(r"<[^>]+>", "", waybar["tooltip"]).replace("━", "")
lines = plain.splitlines()
# An unanswered window reads as a dash, never an invented zero.
assert next(line for line in lines if line.startswith("Hottest account ")).split()[2:] == ["—", "—"], plain
assert next(line for line in lines if line.startswith(" 2 ")).split() == ["2", "—", "—"], plain
assert "1 account without usage data" in plain, plain
assert "1 credential disabled" in plain, plain
assert waybar["text"].endswith("—"), waybar["text"]
assert "synth-omp-pass" not in json.dumps(waybar), waybar
PY

"$BIN" validate || fail "cache with omp pass rows failed validation"

echo OMP_PASS_OMP_OK
