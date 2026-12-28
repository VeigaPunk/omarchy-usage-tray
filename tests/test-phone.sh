#!/usr/bin/env bash
# Phone link: pair → serve → pinned, token-protected read of the cache. Loopback only.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin/ai-usage"
TMP="$(mktemp -d)"
SERVER=""
trap '[[ -n "$SERVER" ]] && kill "$SERVER" 2>/dev/null; rm -rf "$TMP"' EXIT
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config"
export AI_USAGE_CACHE="$TMP/status.json" AI_USAGE_SELECTED="$TMP/selected"
export AI_USAGE_PHONE_DIR="$TMP/phone" AI_USAGE_PROVIDERS="codex google"
AI_USAGE_PHONE_PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
export AI_USAGE_PHONE_PORT
mkdir -p "$HOME"
cat >"$AI_USAGE_CACHE" <<'JSON'
{"version":2,"updated_at":"2026-12-28T12:00:00Z","selected":"codex","providers":{"codex":{"id":"codex","name":"Codex","logo":"C","status":"ok","windows":[{"kind":"weekly","label":"7 days","used_pct":62}]}}}
JSON

if "$BIN" serve 2>/dev/null; then
  echo "FAIL: serve must refuse to run unpaired" >&2
  exit 1
fi

link="$("$BIN" pair --no-service | grep '^aiusage://')"
[[ "$("$BIN" pair --no-service | grep '^aiusage://')" == "$link" ]] || { echo "FAIL: pairing again changed the link" >&2; exit 1; }
for f in key.pem token; do
  [[ "$(stat -c '%a' "$AI_USAGE_PHONE_DIR/$f")" == 600 ]] || { echo "FAIL: $f is not 0600" >&2; exit 1; }
done

"$BIN" serve & SERVER=$!
python3 - "$link" <<'PY'
import hashlib, http.client, json, os, socket, ssl, sys, time
from urllib.parse import parse_qs, urlsplit

query = parse_qs(urlsplit(sys.argv[1]).query)
token, pin, port = query["t"][0], query["fp"][0], int(os.environ["AI_USAGE_PHONE_PORT"])
assert query["v"] == ["1"] and all(h.endswith(f":{port}") for h in query["h"]), query
context = ssl.create_default_context()
context.check_hostname, context.verify_mode = False, ssl.CERT_NONE


def call(path, auth=None, method="GET"):
    conn = http.client.HTTPSConnection("127.0.0.1", port, context=context, timeout=5)
    conn.request(method, path, headers={"Authorization": auth} if auth else {})
    got = hashlib.sha256(conn.sock.getpeercert(binary_form=True)).hexdigest()
    assert got == pin, "certificate does not match the link"
    res = conn.getresponse()
    return res.status, res.read()


for _ in range(50):
    try:
        socket.create_connection(("127.0.0.1", port), 1).close()
        break
    except OSError:
        time.sleep(0.1)
# A client that connects and says nothing must not block the others.
idle = socket.create_connection(("127.0.0.1", port), 5)
status, body = call("/v1/status", f"Bearer {token}")
data = json.loads(body)
assert status == 200 and data["roster"] == ["codex", "google"] and data["selected"] == "codex", data
assert data["providers"]["codex"]["windows"][0]["used_pct"] == 62, data
assert data["updated_at"] == "2026-12-28T12:00:00Z", data
for auth in (None, "Bearer ", "Bearer wrong", f"bearer {token}x", token):
    status, body = call("/v1/status", auth)
    assert status == 401 and b"codex" not in body, (auth, status)
assert call("/v1/../token", f"Bearer {token}")[0] == 404
assert call("/v1/status", f"Bearer {token}", "POST")[0] == 501
idle.close()
print("PHONE_LINK_OK")
PY

"$BIN" unpair >/dev/null
[[ ! -e "$AI_USAGE_PHONE_DIR/token" ]] || { echo "FAIL: unpair kept the token" >&2; exit 1; }
echo "UNPAIR_OK"
