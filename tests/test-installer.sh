#!/usr/bin/env bash
# Installer/uninstaller integration tests in an isolated HOME and XDG tree.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
INSTALL="$ROOT/install.sh"
UNINSTALL="$ROOT/uninstall.sh"
DEPLOY_INSTALL="$ROOT/deploy/install.sh"
BASE_PATH="$PATH"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

while IFS= read -r var; do
  if [[ -n "$var" ]]; then
    unset "$var"
  fi
done < <(compgen -e | grep '^AI_USAGE_' || true)

export AI_USAGE_PROVIDERS=codex
export AI_USAGE_OMP_BIN="$TMP/no-such-omp"
export VERCEL_RAN="$TMP/vercel-ran"

make_shims() {
  local dir="$1"
  local name
  mkdir -p "$dir"
  for name in systemctl omarchy hyprctl pkill pgrep omp vercel; do
    cat >"$dir/$name" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SHIM_LOG"
[[ "${0##*/}" != vercel ]] || touch "$VERCEL_RAN"
SH
    chmod +x "$dir/$name"
  done
}

new_case() {
  local name="$1"
  CASE="$TMP/$name"
  SHIM_DIR="$CASE/shims"
  SHIM_LOG="$CASE/shim.log"
  mkdir -p "$CASE/home" "$SHIM_DIR"
  : >"$SHIM_LOG"
  make_shims "$SHIM_DIR"
  export HOME="$CASE/home"
  export SHIM_LOG
  export PATH="$SHIM_DIR:$BASE_PATH"
  export AI_USAGE_PROVIDERS=codex
  export AI_USAGE_OMP_BIN="$CASE/no-such-omp"
  unset XDG_CONFIG_HOME XDG_CACHE_HOME XDG_STATE_HOME XDG_DATA_HOME || true
}

config_dir() {
  printf '%s' "${XDG_CONFIG_HOME:-$HOME/.config}"
}

prepare_dirs() {
  local cfg_dir
  cfg_dir="$(config_dir)"
  mkdir -p "$cfg_dir/waybar" "$cfg_dir/hypr"
  printf 'monitor=,preferred,auto,1\n' >"$cfg_dir/hypr/hyprland.conf"
}

run() {
  local rc=0
  RUN_OUT="$("$@" 2>"$CASE/stderr")" || rc=$?
  RUN_RC="$rc"
  RUN_ERR="$(cat "$CASE/stderr")"
  return 0
}

assert_rc() {
  local want="$1"
  if [[ "$RUN_RC" -ne "$want" ]]; then
    fail "command exited $RUN_RC, want $want; stderr: $RUN_ERR"
  fi
}

assert_no_traceback() {
  if [[ "$RUN_ERR" == *"Traceback"* ]]; then
    fail "unexpected traceback: $RUN_ERR"
  fi
}

tree_checksum() {
  python3 - "$@" <<'PY'
import hashlib
import os
import stat
import sys

digest = hashlib.sha256()
for raw_root in sys.argv[1:]:
    root = os.path.abspath(raw_root)
    if not os.path.lexists(root):
        digest.update(f"MISSING {root}\n".encode())
        continue
    paths = [root]
    if os.path.isdir(root) and not os.path.islink(root):
        for dirpath, dirnames, filenames in os.walk(root):
            dirnames.sort()
            filenames.sort()
            for name in dirnames + filenames:
                paths.append(os.path.join(dirpath, name))
    for path in sorted(paths):
        rel = os.path.relpath(path, root)
        st = os.lstat(path)
        if stat.S_ISLNK(st.st_mode):
            kind = "l"
        elif stat.S_ISDIR(st.st_mode):
            kind = "d"
        else:
            kind = "f"
        digest.update(f"{root}|{rel}|{kind}|{stat.S_IMODE(st.st_mode):o}".encode())
        if kind == "l":
            digest.update(os.readlink(path).encode())
        elif kind == "f":
            with open(path, "rb") as handle:
                digest.update(handle.read())
        digest.update(b"\n")
print(digest.hexdigest())
PY
}

state_checksum() {
  local cfg_dir
  cfg_dir="$(config_dir)"
  if [[ "$cfg_dir" == "$HOME"/* ]]; then
    tree_checksum "$HOME"
  else
    tree_checksum "$HOME" "$cfg_dir"
  fi
}

backup_count() {
  find "$CASE" -name '*.bak.*' -not -path '*/shims/*' -print 2>/dev/null | wc -l
}

position_fixture() {
  python3 - "$1" "$2" <<'PY'
import json
import sys
from pathlib import Path

position = sys.argv[2]
fixtures = {
    "last": {
        "modules-right": ["clock", "battery"],
        "clock": {"format": "{:%H:%M}"},
        "battery": {"format": "{}"},
    },
    "first": {
        "modules-right": ["bluetooth", "clock"],
        "bluetooth": {"format": "B"},
        "clock": {"format": "{:%H:%M}"},
    },
    "middle": {
        "modules-right": ["clock", "bluetooth", "battery"],
        "clock": {"format": "{:%H:%M}"},
        "bluetooth": {"format": "B"},
        "battery": {"format": "{}"},
    },
    "only": {"modules-right": []},
}
Path(sys.argv[1]).write_text(
    json.dumps(fixtures[position], indent=2, ensure_ascii=False) + "\n",
    encoding="utf-8",
)
PY
}

# Install adds the module at the requested list position; uninstall restores data.
for position in last first middle only; do
  new_case "positions-$position"
  prepare_dirs
  cfg="$(config_dir)/waybar/config.jsonc"
  css="$(config_dir)/waybar/style.css"
  position_fixture "$cfg" "$position"
  cp "$cfg" "$CASE/pre.json"
  printf 'window { color: red; }\n' >"$css"

  run "$INSTALL"
  assert_rc 0
  [[ -s "$SHIM_LOG" ]] || fail "installer did not invoke the shimmed commands"
  grep -q -- '--user daemon-reload' "$SHIM_LOG" || fail "systemctl shim was not used"
  grep -q -- 'restart waybar' "$SHIM_LOG" || fail "omarchy shim was not used"

  python3 - "$cfg" "$position" <<'PY'
import json
import sys
from pathlib import Path

data = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
mods = data["modules-right"]
position = sys.argv[2]
if position == "last":
    assert mods[-1] == "custom/ai-usage", mods
elif position == "first":
    assert mods[0] == "custom/ai-usage", mods
elif position == "middle":
    assert mods[1] == "custom/ai-usage", mods
elif position == "only":
    assert mods == ["custom/ai-usage"], mods
assert "custom/ai-usage" in data
PY

  if [[ "$position" == "first" ]]; then
    python3 - "$cfg" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
data = json.loads(path.read_text(encoding="utf-8"))
module = data.pop("custom/ai-usage")
ordered = {"custom/ai-usage": module, **data}
path.write_text(json.dumps(ordered, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY
  fi

  run "$UNINSTALL"
  assert_rc 0
  assert_no_traceback
  python3 - "$cfg" "$CASE/pre.json" <<'PY'
import json
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
data = json.loads(text)
assert "custom/ai-usage" not in text, text
assert data == json.loads(Path(sys.argv[2]).read_text(encoding="utf-8")), data
PY
done

# JSONC input: comments and trailing commas go, `,}` inside a string stays, and
# a chip block from an older release is replaced rather than duplicated.
new_case "jsonc"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
cat >"$cfg" <<'JSON'
{
  // bar
  "modules-right": ["clock", /* last */ ],
  "clock": { "format": "{a,} // [b, ]", },
}
JSON
cat >"$css" <<'CSS'
/* White-on-gray meters; tiny rounding on the chip. */
#custom-ai-usage { min-width: 1px; }

#custom-ai-usage.stale { opacity: 0.1; }
CSS
run "$INSTALL"
assert_rc 0
[[ "$(cat "$css")" == "$(cat "$ROOT/deploy/waybar-ai-usage.css")" ]] || fail "old chip CSS was not replaced"
run "$UNINSTALL"
assert_rc 0
python3 - "$cfg" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
assert data == {"modules-right": ["clock"], "clock": {"format": "{a,} // [b, ]"}}, data
PY

# References in modules-left/center and group/* modules are removed too.
new_case "group-modules"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
cat >"$cfg" <<'JSON'
{
  "modules-left": ["hyprland/workspaces"],
  "modules-center": ["clock"],
  "modules-right": ["clock", "bluetooth"],
  "group/tray-expander": {
    "orientation": "inherit",
    "modules": ["group/tray"]
  },
  "clock": {
    "format": "{:%H:%M}"
  }
}
JSON
cp "$cfg" "$CASE/pre.json"
run "$INSTALL"
assert_rc 0
python3 - "$cfg" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
data = json.loads(path.read_text(encoding="utf-8"))
data["modules-left"] = ["custom/ai-usage", "hyprland/workspaces", "custom/ai-usage"]
data["modules-center"].append("custom/ai-usage")
data["group/tray-expander"]["modules"].append("custom/ai-usage")
path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
PY
run "$UNINSTALL"
assert_rc 0
assert_no_traceback
python3 - "$cfg" "$CASE/pre.json" <<'PY'
import json
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
data = json.loads(text)
assert "custom/ai-usage" not in text, text
assert data == json.loads(Path(sys.argv[2]).read_text(encoding="utf-8")), data
PY

# XDG_CONFIG_HOME elsewhere leaves the files in ~/.config alone and names the
# real path. Only the CLI writes there: its selection lives in ~/.config/ai-usage.
new_case "xdg-config"
export XDG_CONFIG_HOME="$CASE/xdg"
mkdir -p "$HOME/.config/waybar"
printf '{"sentinel": true}\n' >"$HOME/.config/waybar/config.jsonc"
printf 'sentinel\n' >"$HOME/.config/sentinel.txt"
home_config_before="$(tree_checksum "$HOME/.config/waybar" "$HOME/.config/sentinel.txt")"
prepare_dirs
cfg="$XDG_CONFIG_HOME/waybar/config.jsonc"
css="$XDG_CONFIG_HOME/waybar/style.css"
position_fixture "$cfg" last
cp "$cfg" "$CASE/pre-xdg.json"
printf 'window { color: red; }\n' >"$css"

run "$INSTALL"
assert_rc 0
[[ "$(tree_checksum "$HOME/.config/waybar" "$HOME/.config/sentinel.txt")" == "$home_config_before" ]] || fail "install touched ~/.config"
grep -q 'custom/ai-usage' "$cfg" || fail "XDG waybar config was not merged"
grep -qF "source = $XDG_CONFIG_HOME/hypr/ai-usage.conf" "$XDG_CONFIG_HOME/hypr/hyprland.conf" \
  || fail "hypr source line does not name the XDG path"
if grep -qF 'source = ~/.config/hypr/ai-usage.conf' "$XDG_CONFIG_HOME/hypr/hyprland.conf"; then
  fail "hypr source line kept the ~/.config path for custom XDG_CONFIG_HOME"
fi
[[ -f "$XDG_CONFIG_HOME/systemd/user/ai-usage.service" ]] || fail "service unit missing under XDG"
[[ -f "$XDG_CONFIG_HOME/systemd/user/ai-usage.timer" ]] || fail "timer unit missing under XDG"
env_file="$XDG_CONFIG_HOME/ai-usage/env"
[[ -f "$env_file" ]] || fail "env file missing under XDG"
# The env template is literal text: apart from @HOME@, nothing in it expands,
# and no command it names (a bare `vercel` deploys the directory) is ever run.
python3 - "$ROOT/deploy/install.sh" "$env_file" "$HOME" <<'PY'
import re
import sys
from pathlib import Path

script, env_file, home = sys.argv[1:]
source = Path(script).read_text(encoding="utf-8")
template = re.search(r"<<'?ENV_TEMPLATE_END'? [^\n]*\n(.*?)^ENV_TEMPLATE_END$", source, re.S | re.M)[1]
assert "`vercel`" in template, "the template lost the text this test guards"
written = Path(env_file).read_text(encoding="utf-8")
assert written == template.replace("@HOME@", home), written
PY
[[ "$(stat -c '%a' "$env_file")" == "600" ]] || fail "env file mode is not 600"
[[ -L "$HOME/.local/bin/ai-usage" ]] || fail "launcher symlink missing"

run "$UNINSTALL"
assert_rc 0
[[ "$(tree_checksum "$HOME/.config/waybar" "$HOME/.config/sentinel.txt")" == "$home_config_before" ]] || fail "uninstall touched ~/.config"
python3 - "$cfg" "$CASE/pre-xdg.json" <<'PY'
import json
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
assert "custom/ai-usage" not in text, text
assert json.loads(text) == json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
PY

# Dotfile symlink survives install/uninstall and the target keeps its mode.
new_case "symlink-config"
prepare_dirs
mkdir -p "$CASE/dotfiles/waybar"
target="$CASE/dotfiles/waybar/config.jsonc"
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$target" middle
chmod 640 "$target"
cp "$target" "$CASE/pre-symlink.json"
ln -s "$target" "$cfg"
printf 'window { color: red; }\n' >"$css"
chmod 640 "$css"

run "$INSTALL"
assert_rc 0
[[ -L "$cfg" ]] || fail "config.jsonc symlink was replaced"
grep -q 'custom/ai-usage' "$target" || fail "symlink target was not merged"
[[ "$(stat -c '%a' "$target")" == "640" ]] || fail "target mode changed"
[[ "$(stat -c '%a' "$css")" == "640" ]] || fail "CSS mode changed"
backup="$(find "$CASE/dotfiles/waybar" -maxdepth 1 -name 'config.jsonc.bak.*' | head -n 1)"
[[ -n "$backup" ]] || fail "no backup beside the symlink target"
cmp -s "$backup" "$CASE/pre-symlink.json" || fail "backup is not the pre-install target"

run "$UNINSTALL"
assert_rc 0
[[ -L "$cfg" ]] || fail "config.jsonc symlink was replaced by uninstall"
[[ "$(stat -c '%a' "$target")" == "640" ]] || fail "target mode changed on uninstall"
python3 - "$target" "$CASE/pre-symlink.json" <<'PY'
import json
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
assert "custom/ai-usage" not in text, text
assert json.loads(text) == json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
PY

# A second install is byte-identical and creates no new backups.
new_case "install-twice"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
printf 'window { color: red; }\n' >"$css"
run "$INSTALL"
assert_rc 0
cp "$cfg" "$CASE/first-config.jsonc"
cp "$css" "$CASE/first-style.css"
backups_after_first="$(backup_count)"
[[ "$backups_after_first" -gt 0 ]] || fail "first install made no backup"
run "$INSTALL"
assert_rc 0
cmp -s "$cfg" "$CASE/first-config.jsonc" || fail "config changed on second install"
cmp -s "$css" "$CASE/first-style.css" || fail "CSS changed on second install"
[[ "$(backup_count)" == "$backups_after_first" ]] || fail "second install created a backup"

# User CSS before and after the snippet survives install/uninstall.
new_case "css-user-rules"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
cat >"$css" <<'EOF'
/* user-before */
window { color: red; }
EOF
run "$INSTALL"
assert_rc 0
cat >>"$css" <<'EOF'

/* user-after */
#custom-ai-usage.mine { color: blue; }
EOF
cp "$css" "$CASE/css-user.json"
backups_before="$(backup_count)"
run "$INSTALL"
assert_rc 0
cmp -s "$css" "$CASE/css-user.json" || fail "install changed CSS with user rules after snippet"
run "$INSTALL"
assert_rc 0
cmp -s "$css" "$CASE/css-user.json" || fail "reinstall changed CSS with user rules after snippet"
[[ "$(backup_count)" == "$backups_before" ]] || fail "reinstall changed CSS backups"

run "$UNINSTALL"
assert_rc 0
grep -qF '/* user-before */' "$css" || fail "user CSS before snippet was lost"
grep -qF 'window { color: red; }' "$css" || fail "user rule before snippet was lost"
grep -qF '/* user-after */' "$css" || fail "user CSS after snippet was lost"
grep -qF '#custom-ai-usage.mine { color: blue; }' "$css" || fail "user rule after snippet was lost"
if grep -qF 'custom-ai-usage: white-on-gray' "$css"; then
  fail "managed CSS snippet comment still present"
fi
[[ "$RUN_OUT" == *"edit $(config_dir)/waybar/style.css and delete the #custom-ai-usage rules"* ]] \
  || fail "missing leftover CSS hint: $RUN_OUT"

# Unparsable config: uninstall exits 1, keeps the file, finishes other removals.
new_case "unparsable-config"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
printf 'window { color: red; }\n' >"$css"
run "$INSTALL"
assert_rc 0
printf '{"modules-right": [\n' >"$cfg"
cp "$cfg" "$CASE/corrupt.json"
run "$UNINSTALL"
assert_rc 1
assert_no_traceback
cmp -s "$cfg" "$CASE/corrupt.json" || fail "uninstall modified the unparsable config"
[[ "$RUN_ERR" == *"$cfg"* ]] || fail "stderr did not name the config: $RUN_ERR"
[[ ! -e "$(config_dir)/systemd/user/ai-usage.service" ]] || fail "service unit survived bad config"
[[ ! -e "$(config_dir)/systemd/user/ai-usage.timer" ]] || fail "timer unit survived bad config"
[[ ! -L "$HOME/.local/bin/ai-usage" ]] || fail "symlink survived bad config"
[[ ! -f "$(config_dir)/hypr/ai-usage.conf" ]] || fail "hypr rule survived bad config"
if grep -q 'hypr/ai-usage.conf' "$(config_dir)/hypr/hyprland.conf"; then
  fail "hypr source line survived bad config"
fi

# Dry-run leaves HOME and XDG trees byte-identical and invokes no shims.
new_case "dry-run"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
printf 'window { color: red; }\n' >"$css"
before="$(state_checksum)"
log_before="$(cat "$SHIM_LOG")"
run "$INSTALL" --dry-run
assert_rc 0
[[ "$(state_checksum)" == "$before" ]] || fail "install --dry-run changed state"
[[ "$(cat "$SHIM_LOG")" == "$log_before" ]] || fail "install --dry-run invoked shims"
[[ "$RUN_OUT" == *"would"* && "$RUN_OUT" == *"would update"* ]] \
  || fail "install --dry-run did not print merge_waybar lines: $RUN_OUT"

run "$INSTALL"
assert_rc 0
installed_state="$(state_checksum)"
installed_log="$(cat "$SHIM_LOG")"
run "$UNINSTALL" --dry-run
assert_rc 0
[[ "$(state_checksum)" == "$installed_state" ]] || fail "uninstall --dry-run changed state"
[[ "$(cat "$SHIM_LOG")" == "$installed_log" ]] || fail "uninstall --dry-run invoked shims"
[[ "$RUN_OUT" == *"would"* && "$RUN_OUT" == *"would update"* ]] \
  || fail "uninstall --dry-run did not print merge_waybar lines: $RUN_OUT"
grep -q 'custom/ai-usage' "$cfg" || fail "uninstall --dry-run changed config"
[[ -f "$(config_dir)/systemd/user/ai-usage.service" ]] || fail "uninstall --dry-run removed units"

# --check reports out-of-date state before install and is clean afterwards.
new_case "check-mode"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
printf 'window { color: red; }\n' >"$css"
before="$(state_checksum)"
log_before="$(cat "$SHIM_LOG")"
run "$INSTALL" --check
assert_rc 1
[[ "$(state_checksum)" == "$before" ]] || fail "install --check changed state"
[[ "$(grep -v is-enabled "$SHIM_LOG" || true)" == "$log_before" ]] || fail "install --check invoked shims"
[[ "$RUN_OUT" == *"out of date"* ]] || fail "install --check listed nothing: $RUN_OUT"

run "$INSTALL"
assert_rc 0
grep -qF 'source = ~/.config/hypr/ai-usage.conf' "$(config_dir)/hypr/hyprland.conf" \
  || fail "default hypr source line is wrong"
installed="$(state_checksum)"
installed_log="$(cat "$SHIM_LOG")"
run "$INSTALL" --check
assert_rc 0
[[ "$(state_checksum)" == "$installed" ]] || fail "install --check after install changed state"
[[ "$(grep -v is-enabled "$SHIM_LOG")" == "$(grep -v is-enabled <<<"$installed_log")" ]] ||
  fail "install --check after install changed something"
printf '#!/bin/sh\nexit 1\n' >"$SHIM_DIR/systemctl"
run "$INSTALL" --check
assert_rc 1
[[ "$RUN_OUT" == *"ai-usage.timer (not enabled)"* ]] || fail "--check missed the disabled timer: $RUN_OUT"

# Bad arguments exit 2 before any side effect.
new_case "bad-args"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
printf 'window { color: red; }\n' >"$css"
before="$(state_checksum)"
run "$INSTALL" --bogus
assert_rc 2
[[ "$RUN_ERR" == *"Usage:"* ]] || fail "unknown flag printed no usage"
run "$INSTALL" --dry-run --dry-run
assert_rc 2
run "$INSTALL" extra
assert_rc 2
run "$DEPLOY_INSTALL" --bogus
assert_rc 2
run "$UNINSTALL" --bogus
assert_rc 2
[[ "$RUN_ERR" == *"Usage:"* ]] || fail "unknown uninstall flag printed no usage"
run "$UNINSTALL" --dry-run --dry-run
assert_rc 2
[[ "$(state_checksum)" == "$before" ]] || fail "bad arguments changed state"
[[ ! -s "$SHIM_LOG" ]] || fail "bad arguments invoked shims"
run "$INSTALL" --help
assert_rc 0
run "$UNINSTALL" --help
assert_rc 0
[[ "$(state_checksum)" == "$before" ]] || fail "help changed state"

# Failing systemctl --user warns, finishes the rest, and exits 1.
new_case "systemctl-fails"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
printf 'window { color: red; }\n' >"$css"
cat >"$SHIM_DIR/systemctl" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SHIM_LOG"
exit 1
SH
chmod +x "$SHIM_DIR/systemctl"
run "$INSTALL"
assert_rc 1
assert_no_traceback
[[ "$RUN_ERR" == *"warning"* ]] || fail "missing systemctl warning: $RUN_ERR"
[[ "$RUN_ERR" == *"not enabled"* ]] || fail "missing timer-not-enabled message: $RUN_ERR"
grep -q 'custom/ai-usage' "$cfg" || fail "install aborted before waybar merge"
[[ -L "$HOME/.local/bin/ai-usage" ]] || fail "launcher symlink missing after failed systemctl"
[[ -f "$(config_dir)/systemd/user/ai-usage.service" ]] || fail "service unit missing after failed systemctl"
[[ -f "$(config_dir)/systemd/user/ai-usage.timer" ]] || fail "timer unit missing after failed systemctl"
env_file="$(config_dir)/ai-usage/env"
[[ -f "$env_file" && "$(stat -c '%a' "$env_file")" == "600" ]] \
  || fail "env file missing or wrong mode after failed systemctl"
hypr_rules="$(config_dir)/hypr/ai-usage.conf"
[[ -f "$hypr_rules" ]] || fail "hypr rule missing after failed systemctl"
grep -qF 'source = ~/.config/hypr/ai-usage.conf' "$(config_dir)/hypr/hyprland.conf" \
  || fail "hypr source missing after failed systemctl"
grep -q -- '--user daemon-reload' "$SHIM_LOG" || fail "systemctl shim was not used"

# Uninstall twice: second run is a no-op with exit 0.
new_case "uninstall-twice"
prepare_dirs
cfg="$(config_dir)/waybar/config.jsonc"
css="$(config_dir)/waybar/style.css"
position_fixture "$cfg" last
cp "$cfg" "$CASE/pre-twice.json"
printf 'window { color: red; }\n' >"$css"
run "$INSTALL"
assert_rc 0
run "$UNINSTALL"
assert_rc 0
assert_no_traceback
after_first="$(state_checksum)"
[[ ! -e "$(config_dir)/systemd/user/ai-usage.service" ]] || fail "service unit not removed"
[[ ! -e "$(config_dir)/systemd/user/ai-usage.timer" ]] || fail "timer unit not removed"
[[ ! -L "$HOME/.local/bin/ai-usage" ]] || fail "launcher symlink not removed"
[[ ! -f "$(config_dir)/hypr/ai-usage.conf" ]] || fail "hypr rule not removed"
python3 - "$cfg" "$CASE/pre-twice.json" <<'PY'
import json
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
assert "custom/ai-usage" not in text, text
assert json.loads(text) == json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
PY
run "$UNINSTALL"
assert_rc 0
assert_no_traceback
[[ "$(state_checksum)" == "$after_first" ]] || fail "second uninstall changed state"

[[ ! -e "$VERCEL_RAN" ]] || fail "an installer run executed the vercel CLI"

echo INSTALLER_OK
