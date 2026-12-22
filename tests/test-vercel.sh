#!/usr/bin/env bash
# Vercel meter: CLI billing windows plus AI Gateway Token Pass limits and model
# usage from local stubs — report, 402 fallback to the requests list, both
# failing, missing key, credential files, secret hygiene, a missing CLI, an empty
# report, a refused credits call, and a requests list longer than ten pages.
# Network stays on 127.0.0.1; isolated HOME / XDG + AI_USAGE_* overrides.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin/ai-usage"
TMP="$(mktemp -d)"
STUB_PID=""
trap '[[ -z "$STUB_PID" ]] || kill "$STUB_PID" 2>/dev/null || true; rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

[[ -x "$BIN" ]] || fail "missing executable $BIN"

export HOME="$TMP/home"
export XDG_CACHE_HOME="$TMP/cache-home"
export XDG_CONFIG_HOME="$TMP/config-home"
export XDG_STATE_HOME="$TMP/state-home"
export AI_USAGE_CACHE="$TMP/status.json"
export AI_USAGE_SELECTED="$TMP/selected"
export AI_USAGE_OMP_AGENT_DIR="$TMP/omp-agent"
export AI_USAGE_WAYBAR_CONFIG="$TMP/waybar-absent.jsonc"
export PATH="/usr/bin:/bin"
unset AI_USAGE_PROVIDERS AI_USAGE_VERCEL_GATEWAY_KEY AI_GATEWAY_API_KEY
unset AI_USAGE_VERCEL_TOKEN AI_USAGE_VERCEL_TEAM_ID
unset AI_USAGE_VERCEL_AUTH_FILE AI_USAGE_VERCEL_CONFIG_FILE
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY all_proxy ALL_PROXY
export NO_PROXY="127.0.0.1,localhost"
mkdir -p "$HOME/.local/bin" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$TMP/omp-agent"
printf 'vercel\n' >"$AI_USAGE_SELECTED"

# Fake Vercel CLI: the two billing JSON payloads the real CLI prints.
cat >"$TMP/fake-vercel" <<'SH'
#!/usr/bin/env bash
if [[ " $* " == *" billing usage "* ]]; then
  cat <<'JSON'
{"period":{"from":"2026-12-19T16:33:57.000Z","to":"2027-01-19T08:00:00.000Z"},"context":"synth-team","costUnit":"USD","creditBalance":{"cadence":"monthly","currency":"USD","allocated":20,"used":0.04,"remaining":19.9574836814},"services":[],"totals":{"cost":25.04251631857526}}
JSON
elif [[ " $* " == *" budgets inspect "* ]]; then
  printf '%s\n' '{"spend":{"currentSpend":0,"percentUsed":0,"unit":"usd"},"budget":{"amount":200,"status":"active"}}'
else
  printf 'unexpected vercel args: %s\n' "$*" >&2
  exit 2
fi
SH
chmod +x "$TMP/fake-vercel"
export AI_USAGE_VERCEL_BIN="$TMP/fake-vercel"

# --- local gateway / API stub ------------------------------------------------

cat >"$TMP/server.py" <<'PY'
import json
import os
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer
from urllib.parse import parse_qs, urlsplit

port_file, log_path, report_402 = sys.argv[1], sys.argv[2], sys.argv[3]
state = os.path.dirname(report_402)


def flag(name):
    return os.path.exists(os.path.join(state, name))


GATEWAY_KEYS = {"synth-gateway-key", "synth-file-key"}
CLI_TOKENS = {"synth-cli-token", "synth-file-token"}
TEAM_IDS = {"synth-team-id", "synth-file-team"}

CREDITS = {
    "balance": "-0.119598965",
    "token_pass": {
        "granted": "5",
        "remaining": "0.8488662116",
        "resets_at": "2027-01-19T08:00:00.000Z",
        "window": {
            "limit": "1",
            "resets_at": "2026-12-20T13:52:31.718Z",
            "started_at": "2026-12-20T08:52:31.718Z",
            "used": "1.00578688",
        },
    },
    "total_used": "9.1511337884",
}

REPORT = {
    "results": [
        {
            "model": "moonshotai/kimi-k3.1-pro",
            "total_cost": 1.48,
            "request_count": 100,
            "input_tokens": 1573606,
            "output_tokens": 31606,
            "cached_input_tokens": 5000,
            "reasoning_tokens": 1200,
        },
        {
            "model": "deepseek/deepseek-v4.1-flash",
            "total_cost": 0.25,
            "request_count": 10,
            "input_tokens": 50000,
            "output_tokens": 4000,
            "cached_input_tokens": 0,
            "reasoning_tokens": 0,
        },
    ]
}

PAGE_1 = {
    "requests": [
        {
            "aiModel": "moonshotai/kimi-k3.1-pro",
            "cost": 0.30,
            "billedCost": 0.30,
            "inputTokens": 1000,
            "outputTokens": 200,
            "cachedInputTokens": 10,
            "reasoningTokens": 5,
            "httpStatus": 200,
        },
        {
            "aiModel": "moonshotai/kimi-k3.1-pro",
            "cost": 0.20,
            "billedCost": 0.20,
            "inputTokens": 500,
            "outputTokens": 100,
            "cachedInputTokens": 0,
            "reasoningTokens": 0,
            "httpStatus": 200,
        },
    ],
    "nextCursor": "cursor-2",
}

PAGE_2 = {
    "requests": [
        {
            "aiModel": "deepseek/deepseek-v4.1-flash",
            "cost": 0.05,
            "billedCost": 0.05,
            "inputTokens": 700,
            "outputTokens": 50,
            "cachedInputTokens": 0,
            "reasoningTokens": 0,
            "httpStatus": 200,
        },
        {
            "aiModel": "deepseek/deepseek-v4.1-flash",
            "cost": 0.01,
            "billedCost": 0.01,
            "inputTokens": 100,
            "outputTokens": 0,
            "cachedInputTokens": 0,
            "reasoningTokens": 0,
            "httpStatus": 429,
        },
    ],
    "nextCursor": None,
}


def bearer_token(value):
    prefix = "Bearer "
    if isinstance(value, str) and value.startswith(prefix):
        return value[len(prefix):]
    return None


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass

    def _send(self, status, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def _error(self, status, code, message):
        self._send(status, {"error": {"code": code, "message": message}})

    def do_GET(self):
        auth = self.headers.get("Authorization", "")
        with open(log_path, "a", encoding="utf-8") as fh:
            fh.write(f"{self.command} {self.path} Authorization: {auth}\n")
        parsed = urlsplit(self.path)
        query = parse_qs(parsed.query)
        token = bearer_token(auth)
        if parsed.path == "/v1/credits":
            if token not in GATEWAY_KEYS:
                return self._error(401, "unauthorized", "bad gateway key")
            if flag("credits-500"):
                return self._error(500, "internal", "credits are down")
            return self._send(200, CREDITS)
        if parsed.path == "/v1/report":
            if os.path.exists(report_402):
                return self._error(402, "insufficient_funds", "no positive credit balance")
            if token not in GATEWAY_KEYS:
                return self._error(401, "unauthorized", "bad gateway key")
            if (
                query.get("group_by") != ["model"]
                or "start_date" not in query
                or "end_date" not in query
            ):
                return self._error(400, "bad_request", "missing report query")
            return self._send(200, {"results": []} if flag("report-empty") else REPORT)
        if parsed.path == "/ai-gateway/requests/list":
            team = (query.get("teamId") or [""])[0]
            if token not in CLI_TOKENS or team not in TEAM_IDS:
                return self._error(401, "unauthorized", "bad CLI token or team")
            # The real endpoint rejects unknown query keys: `next` is a 400,
            # only `cursor` pages.
            if "next" in query:
                return self._error(400, "bad_request", "should NOT have additional property `next`")
            nxt = (query.get("cursor") or [None])[0]
            if flag("twelve-pages"):
                page = int(nxt or 1)
                following = str(page + 1) if page < 12 else None
                return self._send(200, {"requests": PAGE_1["requests"][:1], "nextCursor": following})
            if nxt is None:
                return self._send(200, PAGE_1)
            if nxt == "cursor-2":
                return self._send(200, PAGE_2)
            return self._error(400, "bad_request", "unexpected cursor")
        return self._error(404, "not_found", "unknown route")


server = HTTPServer(("127.0.0.1", 0), Handler)
tmp_port = port_file + ".tmp"
with open(tmp_port, "w", encoding="utf-8") as fh:
    fh.write(str(server.server_address[1]))
os.replace(tmp_port, port_file)
server.serve_forever()
PY

: >"$TMP/http.log"
python3 "$TMP/server.py" "$TMP/port" "$TMP/http.log" "$TMP/report-402" >"$TMP/server.log" 2>&1 &
STUB_PID=$!
for _ in $(seq 1 50); do
  [[ -s "$TMP/port" ]] && break
  sleep 0.1
done
[[ -s "$TMP/port" ]] || fail "HTTP stub did not start: $(cat "$TMP/server.log" 2>/dev/null || true)"
PORT="$(cat "$TMP/port")"

export AI_USAGE_VERCEL_GATEWAY_URL="http://127.0.0.1:$PORT"
export AI_USAGE_VERCEL_API_URL="http://127.0.0.1:$PORT"
export AI_USAGE_VERCEL_GATEWAY_KEY="synth-gateway-key"
export AI_USAGE_VERCEL_TOKEN="synth-cli-token"
export AI_USAGE_VERCEL_TEAM_ID="synth-team-id"

reset_case() {
  rm -f "$AI_USAGE_CACHE" "$TMP"/{report-402,report-empty,credits-500,twelve-pages}
  : >"$TMP/http.log"
  printf 'vercel\n' >"$AI_USAGE_SELECTED"
}

# --- 1: report 200 — Token Pass windows, model table, chip, tooltip, TUI ------

reset_case
out="$("$BIN" probe vercel 2>"$TMP/probe-1.err")" || fail "case-1 probe exited $?"
[[ "$out" == vercel\ ok* ]] || fail "case-1 probe summary: $out"
mode="$(stat -c '%a' "$AI_USAGE_CACHE")"
[[ "$mode" == "600" ]] || fail "case-1 cache mode $mode want 600"
python3 - "$AI_USAGE_CACHE" <<'PY'
import json
import sys

rec = json.load(open(sys.argv[1], encoding="utf-8"))["providers"]["vercel"]
assert rec["status"] == "ok", rec
kinds = [w["kind"] for w in rec["windows"]]
assert kinds == ["credits", "budget", "token-pass-5h", "token-pass", "spend"], kinds
by_kind = {w["kind"]: w for w in rec["windows"]}
assert by_kind["token-pass-5h"]["used_pct"] == 100, by_kind["token-pass-5h"]
assert abs(by_kind["token-pass"]["used_pct"] - 83.02) < 0.1, by_kind["token-pass"]
gw = rec["ai_gateway"]
assert gw["source"] == "report", gw
assert len(gw["models"]) == 2, gw
first = gw["models"][0]
assert first["model"] == "moonshotai/kimi-k3.1-pro", first
assert first["cost_usd"] == 1.48, first
credits = by_kind["credits"]
assert abs(credits["used_pct"] - 8.85) < 0.1, credits
extra = credits["extra"]
assert extra["spent_usd"] == 1.77, extra
assert extra["budget_usd"] == 20.0, extra
assert extra["remaining_usd"] == 18.23, extra
assert extra["platform_usd"] == 0.04, extra
assert extra["gateway_usd"] == 1.73, extra
assert gw["balance_usd"] == -0.119598965, gw
assert gw["total_used_usd"] == 9.1511337884, gw
PY
"$BIN" waybar >"$TMP/waybar-1.json" 2>"$TMP/waybar-1.err" || fail "case-1 waybar exited $?"
python3 - "$TMP/waybar-1.json" <<'PY'
import json
import sys

payload = json.load(open(sys.argv[1], encoding="utf-8"))
text = payload["text"]
assert "▲" in text, text
assert "$25.04" in text, text
# Three meter tracks: credit, budget, Token Pass 5-hour. The full 5-hour bar
# also carries its white fill span inside the track.
assert text.count("<span bgcolor='#3a3a3a'>") == 3, text
assert payload["alt"] == "vercel", payload
classes = payload["class"]
assert "ok" in classes and "critical" in classes, classes
tip = payload["tooltip"]
for needle in (
    "Token Pass 5-hour",
    "Token Pass month",
    "AI Gateway models",
    "moonshotai/kimi-k3.1-pro",
    "$1.48",
    "$1.77 of $20.00",
    "$18.23 left",
    "AI Gateway credit -$0.12",
    "$9.15 used",
):
    assert needle in tip, (needle, tip)
PY
"$BIN" validate >"$TMP/validate-1.out" 2>&1 || fail "case-1 validate failed: $(cat "$TMP/validate-1.out")"
grep -q 'VALID' "$TMP/validate-1.out" || fail "case-1 validate did not print VALID: $(cat "$TMP/validate-1.out")"
"$BIN" tui --dump >"$TMP/tui-1.txt" 2>"$TMP/tui-1.err" || fail "case-1 tui exited $?"
grep -q 'AI Gateway models' "$TMP/tui-1.txt" || fail "case-1 TUI lacks the gateway block"
grep -q 'moonshotai/kimi-k3.1-pro' "$TMP/tui-1.txt" || fail "case-1 TUI lacks the model row"

# --- 2: report 402 — fall back to the paginated requests list -----------------

reset_case
touch "$TMP/report-402"
out="$("$BIN" probe vercel 2>"$TMP/probe-2.err")" || fail "case-2 probe exited $?"
[[ "$out" == vercel\ ok* ]] || fail "case-2 probe summary: $out"
python3 - "$AI_USAGE_CACHE" <<'PY'
import json
import sys

rec = json.load(open(sys.argv[1], encoding="utf-8"))["providers"]["vercel"]
gw = rec["ai_gateway"]
assert gw["source"] == "requests", gw
models = gw["models"]
assert len(models) == 2, models
first, second = models
assert first["model"] == "moonshotai/kimi-k3.1-pro", first
assert first["cost_usd"] == 0.5, first
assert first["requests"] == 2, first
assert second["model"] == "deepseek/deepseek-v4.1-flash", second
assert second["cost_usd"] == 0.06, second
assert second["requests"] == 2, second
assert second["errors"] == 1, second
credits = next(w for w in rec["windows"] if w["kind"] == "credits")
assert abs(credits["used_pct"] - 3.0) < 0.1, credits
assert credits["extra"]["gateway_usd"] == 0.56, credits
assert credits["extra"]["spent_usd"] == 0.6, credits
PY
"$BIN" waybar >"$TMP/waybar-2.json" 2>"$TMP/waybar-2.err" || fail "case-2 waybar exited $?"
python3 - "$TMP/waybar-2.json" <<'PY'
import json
import sys

tip = json.load(open(sys.argv[1], encoding="utf-8"))["tooltip"]
assert "requests list" in tip, tip
PY
[[ "$(grep -c '/ai-gateway/requests/list' "$TMP/http.log")" == 2 ]] ||
  fail "case-2 requests list did not paginate exactly twice: $(cat "$TMP/http.log")"
grep -q 'GET /ai-gateway/requests/list?[^ ]*cursor=cursor-2' "$TMP/http.log" ||
  fail "case-2 second requests page lacked cursor=cursor-2: $(cat "$TMP/http.log")"

# --- 3: both endpoints fail — billing windows still render --------------------

reset_case
touch "$TMP/report-402"
DEAD_URL="http://127.0.0.1:1"
out="$(
  AI_USAGE_VERCEL_API_URL="$DEAD_URL" AI_USAGE_VERCEL_GATEWAY_URL="$DEAD_URL" \
    "$BIN" probe vercel 2>"$TMP/probe-3.err"
)" || fail "case-3 probe exited $?"
[[ "$out" == vercel\ ok* ]] || fail "case-3 probe summary: $out"
python3 - "$AI_USAGE_CACHE" <<'PY'
import json
import sys

rec = json.load(open(sys.argv[1], encoding="utf-8"))["providers"]["vercel"]
assert rec["status"] == "ok", rec
kinds = [w["kind"] for w in rec["windows"]]
assert kinds == ["credits", "budget", "spend"], kinds
gw = rec["ai_gateway"]
error = gw.get("error")
assert isinstance(error, str) and error and len(error) < 40, gw
credits = next(w for w in rec["windows"] if w["kind"] == "credits")
assert credits["used_pct"] == 0.2, credits
assert credits["extra"]["gateway_usd"] == 0.0, credits
assert credits["extra"]["spent_usd"] == 0.04, credits
PY
"$BIN" waybar >"$TMP/waybar-3.json" 2>"$TMP/waybar-3.err" || fail "case-3 waybar exited $?"
python3 - "$TMP/waybar-3.json" "$AI_USAGE_CACHE" <<'PY'
import json
import sys

payload = json.load(open(sys.argv[1], encoding="utf-8"))
rec = json.load(open(sys.argv[2], encoding="utf-8"))["providers"]["vercel"]
error = rec["ai_gateway"]["error"]
text = payload["text"]
assert "$25.04" in text, text
assert text.count("bgcolor=") == 2, text
tip = payload["tooltip"]
assert "AI Gateway models:" in tip and error in tip, (error, tip)
classes = payload["class"]
assert "ok" in classes and "critical" not in classes, classes
PY

# --- 4: no gateway key --------------------------------------------------------

reset_case
unset AI_USAGE_VERCEL_GATEWAY_KEY AI_GATEWAY_API_KEY
rm -f "$TMP/omp-agent/agent.db"
out="$("$BIN" probe vercel 2>"$TMP/probe-4.err")" || fail "case-4 probe exited $?"
[[ "$out" == vercel\ ok* ]] || fail "case-4 probe summary: $out"
python3 - "$AI_USAGE_CACHE" <<'PY'
import json
import sys

rec = json.load(open(sys.argv[1], encoding="utf-8"))["providers"]["vercel"]
assert rec["status"] == "ok", rec
assert rec["ai_gateway"]["error"] == "no_key", rec["ai_gateway"]
kinds = [w["kind"] for w in rec["windows"]]
assert not any(k.startswith("token-pass") for k in kinds), kinds
credits = next(w for w in rec["windows"] if w["kind"] == "credits")
assert credits["used_pct"] == 0.2, credits
assert "balance_usd" not in rec["ai_gateway"], rec["ai_gateway"]
PY

# --- 5: credentials resolved from OMP's DB and the CLI's files ----------------

reset_case
unset AI_USAGE_VERCEL_GATEWAY_KEY AI_GATEWAY_API_KEY
unset AI_USAGE_VERCEL_TOKEN AI_USAGE_VERCEL_TEAM_ID
mkdir -p "$TMP/omp-agent" "$HOME/.local/share/com.vercel.cli"
python3 - "$TMP/omp-agent/agent.db" <<'PY'
import sqlite3
import sys

conn = sqlite3.connect(sys.argv[1])
conn.execute(
    "CREATE TABLE auth_credentials (id INTEGER PRIMARY KEY, provider TEXT, "
    "credential_type TEXT, data TEXT, disabled_cause TEXT)"
)
conn.execute(
    "INSERT INTO auth_credentials (id, provider, credential_type, data, disabled_cause) "
    "VALUES (1, 'vercel-ai-gateway', 'api_key', ?, 'disabled')",
    ('{"key":"synth-disabled-key","source":"login"}',),
)
conn.execute(
    "INSERT INTO auth_credentials (id, provider, credential_type, data, disabled_cause) "
    "VALUES (2, 'vercel-ai-gateway', 'api_key', ?, NULL)",
    ('{"key":"synth-file-key","source":"login"}',),
)
conn.commit()
conn.close()
PY
printf '%s\n' '{"token":"synth-file-token"}' >"$HOME/.local/share/com.vercel.cli/auth.json"
printf '%s\n' '{"currentTeam":"synth-file-team"}' >"$HOME/.local/share/com.vercel.cli/config.json"
touch "$TMP/report-402"
out="$("$BIN" probe vercel 2>"$TMP/probe-5.err")" || fail "case-5 probe exited $?"
[[ "$out" == vercel\ ok* ]] || fail "case-5 probe summary: $out"
python3 - "$AI_USAGE_CACHE" <<'PY'
import json
import sys

rec = json.load(open(sys.argv[1], encoding="utf-8"))["providers"]["vercel"]
gw = rec["ai_gateway"]
assert gw["source"] == "requests", gw
assert gw["models"][0]["model"] == "moonshotai/kimi-k3.1-pro", gw
assert gw["models"][0]["cost_usd"] == 0.5, gw
credits = next(w for w in rec["windows"] if w["kind"] == "credits")
assert abs(credits["used_pct"] - 3.0) < 0.1, credits
PY
python3 - "$TMP/http.log" <<'PY'
import sys

lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
gw_auth = "Bearer " + "synth-file-key"
cli_auth = "Bearer " + "synth-file-token"
credits = [line for line in lines if "GET /v1/credits" in line]
assert credits and all(gw_auth in line for line in credits), lines
requests = [line for line in lines if "/ai-gateway/requests/list" in line]
assert requests, lines
assert all("teamId=synth-file-team" in line for line in requests), requests
assert all(cli_auth in line for line in requests), requests
PY

# --- 6: secrets stay out of cache, chip, TUI, and probe stderr ----------------

reset_case
# First with the file credentials from case 5, then with the env credentials.
"$BIN" probe vercel >"$TMP/probe-6-files.out" 2>"$TMP/probe-6-files.err" ||
  fail "case-6 file probe exited $?"
export AI_USAGE_VERCEL_GATEWAY_KEY="synth-gateway-key"
export AI_USAGE_VERCEL_TOKEN="synth-cli-token"
export AI_USAGE_VERCEL_TEAM_ID="synth-team-id"
"$BIN" probe vercel >"$TMP/probe-6-env.out" 2>"$TMP/probe-6-env.err" ||
  fail "case-6 env probe exited $?"
"$BIN" waybar >"$TMP/waybar-6.json" 2>"$TMP/waybar-6.err" || fail "case-6 waybar exited $?"
"$BIN" tui --dump >"$TMP/tui-6.txt" 2>"$TMP/tui-6.err" || fail "case-6 tui exited $?"
python3 - "$AI_USAGE_CACHE" "$TMP/waybar-6.json" "$TMP/tui-6.txt" "$TMP" <<'PY'
import glob
import os
import sys

cache, waybar, tui, tmp = sys.argv[1:5]
needles = (
    "synth-gateway-key",
    "synth-cli-token",
    "synth-file-key",
    "synth-file-token",
    "synth-disabled-key",
)
files = [cache, waybar, tui] + sorted(glob.glob(os.path.join(tmp, "probe-*.err")))
for path in files:
    text = open(path, encoding="utf-8", errors="replace").read()
    for needle in needles:
        assert needle not in text, (needle, path)
PY

# --- 7: missing Vercel CLI ----------------------------------------------------

reset_case
unset AI_USAGE_VERCEL_GATEWAY_KEY AI_GATEWAY_API_KEY
unset AI_USAGE_VERCEL_TOKEN AI_USAGE_VERCEL_TEAM_ID
rm -f "$TMP/omp-agent/agent.db"
export AI_USAGE_VERCEL_BIN=/nonexistent
rc=0
out="$("$BIN" probe vercel 2>"$TMP/probe-7.err")" || rc=$?
[[ "$rc" == 3 ]] || fail "case-7 probe exited $rc, want 3"
[[ "$out" == "vercel unauth no_cli" ]] || fail "case-7 probe summary: $out"

# --- 8: a report with no rows is zero spend, not an outage --------------------

export AI_USAGE_VERCEL_BIN="$TMP/fake-vercel"
export AI_USAGE_VERCEL_GATEWAY_KEY="synth-gateway-key"
export AI_USAGE_VERCEL_TOKEN="synth-cli-token"
export AI_USAGE_VERCEL_TEAM_ID="synth-team-id"
reset_case
touch "$TMP/report-empty"
"$BIN" probe vercel >/dev/null || fail "case-8 probe exited $?"
tip="$("$BIN" waybar | jq -r .tooltip)"
[[ "$tip" == *"AI Gateway models: no usage this cycle"* && "$tip" != *unavailable* ]] ||
  fail "case-8 empty report tooltip: $tip"

# --- 9: refused credits call shows its reason ---------------------------------

reset_case
touch "$TMP/credits-500"
"$BIN" probe vercel >/dev/null || fail "case-9 probe exited $?"
tip="$("$BIN" waybar | jq -r .tooltip)"
[[ "$tip" == *"AI Gateway credit: http_500"* ]] || fail "case-9 credits tooltip: $tip"

# --- 10: every page counts; a list cut by the time budget says so -------------

reset_case
touch "$TMP/report-402" "$TMP/twelve-pages"
"$BIN" probe vercel >/dev/null || fail "case-10 probe exited $?"
jq -e '.providers.vercel | .ai_gateway.models[0].requests == 12 and .ai_gateway.models[0].cost_usd == 3.6
  and (.ai_gateway | has("truncated") | not) and (has("reason") | not)' "$AI_USAGE_CACHE" >/dev/null ||
  fail "case-10 lost pages: $(jq -c .providers.vercel.ai_gateway "$AI_USAGE_CACHE")"

rm -f "$AI_USAGE_CACHE"
python3 - "$BIN" <<'PY'
import importlib.machinery
import importlib.util
import sys

sys.dont_write_bytecode = True
loader = importlib.machinery.SourceFileLoader("ai_usage", sys.argv[1])
mod = importlib.util.module_from_spec(importlib.util.spec_from_loader("ai_usage", loader))
loader.exec_module(mod)
mod.VERCEL_LIST_BUDGET_SEC = 0
assert mod.main(["probe", "vercel"]) == 0
PY
tip="$("$BIN" waybar | jq -r .tooltip)"
[[ "$tip" == *partial_usage* && "$tip" == *"newest 1 requests only, spend is higher"* ]] ||
  fail "case-10 truncated list tooltip: $tip"

echo VERCEL_OK
