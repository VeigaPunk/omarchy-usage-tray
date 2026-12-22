#!/usr/bin/env bash
# Merge the Waybar chip + user timer on this Omarchy machine.
# Never touch ~/.local/share/omarchy. Never `omarchy refresh waybar`.
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: deploy/install.sh [--dry-run | --check | --uninstall | -h | --help]

Install (or check) the omarchy-usage-tray Waybar chip and user timer.
  --dry-run    show what would change without touching anything
  --check      exit 0 when everything is current, 1 otherwise
  --uninstall  run uninstall.sh
  -h, --help   show this help
EOF
}

mode="${1:-}"
if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi
case "$mode" in
  "" | --dry-run | --check | --uninstall) ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="$ROOT/bin/ai-usage"
BIN_LINK="$HOME/.local/bin/ai-usage"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
WAYBAR_DIR="$CONFIG_DIR/waybar"
CFG="$WAYBAR_DIR/config.jsonc"
CSS="$WAYBAR_DIR/style.css"
HYPR="$CONFIG_DIR/hypr"
HYPR_RULES="$HYPR/ai-usage.conf"
HYPR_MAIN="$HYPR/hyprland.conf"
UNIT_DIR="$CONFIG_DIR/systemd/user"
ENV_DIR="$CONFIG_DIR/ai-usage"
ENV_FILE="$ENV_DIR/env"
MERGE="$ROOT/deploy/merge_waybar.py"
SNIPPET="$ROOT/deploy/waybar-ai-usage.css"
# shellcheck disable=SC2088  # Waybar expands ~ through sh; keep the literal tilde.
WAYBAR_BIN="~/.local/bin/ai-usage"

read -r -d '' HYPR_RULES_CONTENT <<'EOF' || true
# omarchy-usage-tray TUI — same float as other Omarchy TUIs
windowrule = tag +floating-window, match:class ^(org.omarchy.ai-usage)$
windowrule = float on, match:class ^(org.omarchy.ai-usage)$
windowrule = center on, match:class ^(org.omarchy.ai-usage)$
windowrule = size 875 600, match:class ^(org.omarchy.ai-usage)$
EOF

# Quoted, so nothing in it runs: unquoted, the backticks below ran `vercel`,
# which deploys the current directory.
read -r -d '' ENV_TEMPLATE <<'ENV_TEMPLATE_END' || true
# Local environment for ai-usage.service (optional; the unit tolerates it
# being absent). Values are literal: no shell expansion happens here.
#AI_USAGE_OMP_BIN=@HOME@/.local/bin/omp
# Mistral monthly spend limit in USD; resets each calendar month (UTC).
#AI_USAGE_MISTRAL_MONTHLY_BUDGET=165
#AI_USAGE_AMR_DIR=@HOME@/.config/ai-usage/amr
# Vercel CLI for the Vercel meter; defaults to `vercel` on PATH.
#AI_USAGE_VERCEL_BIN=@HOME@/.local/share/fnm/aliases/default/bin/vercel
#AI_USAGE_VERCEL_SCOPE=your-team-slug
# Optional: AI Gateway key for Token Pass windows and per-model spend (defaults
# to AI_GATEWAY_API_KEY or OMP's stored vercel-ai-gateway credential).
#AI_USAGE_VERCEL_GATEWAY_KEY=
#AI_USAGE_VERCEL_TOKEN=
#AI_USAGE_VERCEL_TEAM_ID=
ENV_TEMPLATE_END

if [[ "$mode" == "--uninstall" ]]; then
  exec bash "$ROOT/uninstall.sh"
fi

if [[ -e "$BIN_LINK" && ! -L "$BIN_LINK" ]]; then
  echo "install: $BIN_LINK exists and is not a symlink; move it aside first" >&2
  exit 1
fi
if [[ ! -x "$BIN" ]]; then
  echo "install: missing $BIN" >&2
  exit 1
fi

if [[ "$mode" == "--check" ]]; then
  dirty=0
  if [[ ! -L "$BIN_LINK" ]]; then
    echo "out of date: $BIN_LINK (missing symlink)"
    dirty=1
  elif [[ "$(readlink "$BIN_LINK")" != "$BIN" ]]; then
    echo "out of date: $BIN_LINK -> $(readlink "$BIN_LINK") (want $BIN)"
    dirty=1
  fi
  if [[ ! -f "$CFG" ]]; then
    echo "out of date: $CFG (missing)"
    dirty=1
  elif ! python3 "$MERGE" install --config "$CFG" --css "$CSS" --snippet "$SNIPPET" --bin "$WAYBAR_BIN" --check; then
    dirty=1
  fi
  if ! cmp -s "$ROOT/systemd/ai-usage.service" "$UNIT_DIR/ai-usage.service"; then
    echo "out of date: $UNIT_DIR/ai-usage.service"
    dirty=1
  fi
  if ! cmp -s "$ROOT/systemd/ai-usage.timer" "$UNIT_DIR/ai-usage.timer"; then
    echo "out of date: $UNIT_DIR/ai-usage.timer"
    dirty=1
  fi
  if ! systemctl --user is-enabled --quiet ai-usage.timer 2>/dev/null; then
    echo "out of date: ai-usage.timer (not enabled)"
    dirty=1
  fi
  if [[ -d "$HYPR" ]]; then
    if [[ ! -f "$HYPR_RULES" ]] || ! cmp -s - "$HYPR_RULES" <<<"$HYPR_RULES_CONTENT"; then
      echo "out of date: $HYPR_RULES"
      dirty=1
    fi
  fi
  if [[ "$dirty" -eq 0 ]]; then
    echo "omarchy-usage-tray is up to date"
    exit 0
  fi
  exit 1
fi

if [[ ! -f "$CFG" ]]; then
  echo "install: missing $CFG (is this an Omarchy / Waybar machine?)" >&2
  exit 1
fi

if [[ "$mode" == "--dry-run" ]]; then
  echo "dry-run: would link $BIN_LINK -> $BIN"
  python3 "$MERGE" install --config "$CFG" --css "$CSS" --snippet "$SNIPPET" --bin "$WAYBAR_BIN" --dry-run
  echo "dry-run: would install $UNIT_DIR/ai-usage.service"
  echo "dry-run: would install $UNIT_DIR/ai-usage.timer"
  if [[ ! -e "$ENV_FILE" ]]; then
    echo "dry-run: would create $ENV_FILE (mode 600)"
  fi
  if [[ -d "$HYPR" ]]; then
    echo "dry-run: would write $HYPR_RULES"
    if [[ -f "$HYPR_MAIN" ]] && ! grep -q 'org.omarchy.ai-usage' "$HYPR_MAIN" && ! grep -q 'hypr/ai-usage.conf' "$HYPR_MAIN"; then
      echo "dry-run: would add the source line to $HYPR_MAIN"
    fi
  fi
  echo "dry-run: would run systemctl --user daemon-reload and enable --now ai-usage.timer"
  echo "dry-run: would run $BIN probe"
  if command -v omarchy >/dev/null 2>&1; then
    echo "dry-run: would restart waybar via omarchy"
  elif command -v hyprctl >/dev/null 2>&1; then
    echo "dry-run: would restart waybar via hyprctl"
  fi
  exit 0
fi

chmod +x "$BIN" "$ROOT/install.sh" "$ROOT/deploy/install.sh" || true

# The chip points at the installed symlink, not at this checkout: Waybar runs
# module commands through sh, so the module keeps working if the repo moves.
mkdir -p "$HOME/.local/bin"
ln -sfn "$BIN" "$BIN_LINK"

python3 "$MERGE" install --config "$CFG" --css "$CSS" --snippet "$SNIPPET" --bin "$WAYBAR_BIN"

mkdir -p "$UNIT_DIR"
install -m 644 "$ROOT/systemd/ai-usage.service" "$UNIT_DIR/ai-usage.service"
install -m 644 "$ROOT/systemd/ai-usage.timer" "$UNIT_DIR/ai-usage.timer"

# Machine-local knobs (AI_USAGE_OMP_BIN, the Mistral budget, …) live outside the unit
# so re-running this installer never clobbers them. systemd expands neither
# variables nor %h inside the file, so the template carries literal paths.
mkdir -p "$ENV_DIR"
if [[ ! -e "$ENV_FILE" ]]; then
  env_tmp="$(mktemp "$ENV_DIR/.env.XXXXXX")" # created 0600
  printf '%s\n' "${ENV_TEMPLATE//@HOME@/"$HOME"}" >"$env_tmp"
  mv "$env_tmp" "$ENV_FILE"
fi

timer_failed=0
if ! systemctl --user daemon-reload || ! systemctl --user enable --now ai-usage.timer; then
  echo "install: warning: systemctl --user failed; ai-usage.timer is not enabled" >&2
  timer_failed=1
fi

if [[ -d "$HYPR" ]]; then
  hypr_tmp="$(mktemp "$HYPR/.ai-usage.conf.XXXXXX")"
  printf '%s\n' "$HYPR_RULES_CONTENT" >"$hypr_tmp"
  chmod 644 "$hypr_tmp"
  mv -f "$hypr_tmp" "$HYPR_RULES"
  if [[ -f "$HYPR_MAIN" ]] && ! grep -q 'org.omarchy.ai-usage' "$HYPR_MAIN" && ! grep -q 'hypr/ai-usage.conf' "$HYPR_MAIN"; then
    # shellcheck disable=SC2088  # Hyprland expands ~; keep the default literal path.
    source_line="~/.config/hypr/ai-usage.conf"
    if [[ -n "${XDG_CONFIG_HOME:-}" && "${XDG_CONFIG_HOME%/}" != "$HOME/.config" ]]; then
      source_line="$HYPR_RULES"
    fi
    printf '\n# omarchy-usage-tray\nsource = %s\n' "$source_line" >>"$HYPR_MAIN"
  fi
  if command -v hyprctl >/dev/null 2>&1; then
    hyprctl reload >/dev/null 2>&1 || true
  fi
fi

"$BIN" probe >/dev/null 2>&1 || true

if command -v omarchy >/dev/null 2>&1; then
  omarchy restart waybar >/dev/null 2>&1 || true
elif command -v hyprctl >/dev/null 2>&1; then
  pkill -x waybar >/dev/null 2>&1 || true
  hyprctl dispatch exec waybar >/dev/null 2>&1 || true
fi

echo "omarchy-usage-tray installed"
echo "  binary  $BIN_LINK -> $BIN"
echo "  waybar  custom/ai-usage  (left/scroll = providers)"
echo "  timer   systemd --user ai-usage.timer (5 min)"
if [[ "$timer_failed" -eq 1 ]]; then
  echo "install: ai-usage.timer is not enabled; run systemctl --user enable --now ai-usage.timer once the user bus is available" >&2
  exit 1
fi
