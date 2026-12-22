#!/usr/bin/env bash
# Stop the usage timer, remove the launcher symlink and user units, and drop the
# custom/ai-usage Waybar module (config, CSS snippet) and Hyprland rule.
# Leaves the env file in place and keeps Waybar backups (*.bak.*).
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: uninstall.sh [--dry-run | -h | --help]

Remove the omarchy-usage-tray Waybar module, user units and launcher symlink.
  --dry-run   show what would be removed without touching anything
  -h, --help  show this help
EOF
}

dry_run=0
if [[ $# -gt 1 ]]; then
  usage >&2
  exit 2
fi
case "${1:-}" in
  "") ;;
  --dry-run) dry_run=1 ;;
  -h | --help)
    usage
    exit 0
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac

ROOT="$(cd "$(dirname "$0")" && pwd)"
BIN="$ROOT/bin/ai-usage"
LINK="$HOME/.local/bin/ai-usage"
CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}"
WAYBAR_DIR="$CONFIG_DIR/waybar"
CFG="$WAYBAR_DIR/config.jsonc"
CSS="$WAYBAR_DIR/style.css"
HYPR="$CONFIG_DIR/hypr"
HYPR_MAIN="$HYPR/hyprland.conf"
HYPR_RULES="$HYPR/ai-usage.conf"
UNIT_DIR="$CONFIG_DIR/systemd/user"
MERGE="$ROOT/deploy/merge_waybar.py"
SNIPPET="$ROOT/deploy/waybar-ai-usage.css"

merge_rc=0
if [[ "$dry_run" -eq 1 ]]; then
  if [[ -e "$UNIT_DIR/ai-usage.service" || -e "$UNIT_DIR/ai-usage.timer" ]]; then
    echo "dry-run: would disable --now ai-usage.timer"
    echo "dry-run: would remove $UNIT_DIR/ai-usage.service and $UNIT_DIR/ai-usage.timer"
  fi
  if [[ -L "$LINK" ]]; then
    target="$(readlink -f "$LINK" || true)"
    if [[ "$target" == "$BIN" ]]; then
      echo "dry-run: would remove $LINK"
    fi
  fi
  python3 "$MERGE" remove --config "$CFG" --css "$CSS" --snippet "$SNIPPET" --hyprland "$HYPR_MAIN" --dry-run || merge_rc=$?
  if [[ -f "$HYPR_RULES" ]]; then
    echo "dry-run: would remove $HYPR_RULES"
  fi
  if command -v omarchy >/dev/null 2>&1; then
    echo "dry-run: would restart waybar via omarchy"
  fi
  echo "dry-run: no changes made"
  if [[ "$merge_rc" -ne 0 ]]; then
    exit 1
  fi
  exit 0
fi

systemctl --user disable --now ai-usage.timer >/dev/null 2>&1 || true
rm -f "$UNIT_DIR/ai-usage.service" "$UNIT_DIR/ai-usage.timer"
systemctl --user daemon-reload >/dev/null 2>&1 || true

if [[ -L "$LINK" ]]; then
  target="$(readlink -f "$LINK" || true)"
  if [[ "$target" == "$BIN" ]]; then
    rm -f "$LINK"
    echo "removed $LINK"
  fi
fi

python3 "$MERGE" remove --config "$CFG" --css "$CSS" --snippet "$SNIPPET" --hyprland "$HYPR_MAIN" || merge_rc=$?

if [[ -f "$HYPR_RULES" ]]; then
  rm -f "$HYPR_RULES"
  echo "removed $HYPR_RULES"
fi

if command -v omarchy >/dev/null 2>&1; then
  omarchy restart waybar >/dev/null 2>&1 || true
fi

echo "Waybar timer and units removed."
echo "Quattro: omarchy plugin remove io.github.veigapunk.usage-tray"
if [[ "$merge_rc" -ne 0 ]]; then
  exit 1
fi
