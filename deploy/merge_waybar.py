#!/usr/bin/env python3
"""Merge or remove custom/ai-usage in Waybar config/CSS and Hyprland config.

JSONC comments are dropped whenever a config is rewritten, so every change is
backed up first.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import stat
import sys
import tempfile
import time
from pathlib import Path

MODULE_ID = "custom/ai-usage"
MODULE_LISTS = ("modules-left", "modules-center", "modules-right")
# The snippet with whichever header comment a release gave it.
MANAGED_CSS_BLOCK = re.compile(
    r"/\*[^*]*(?:custom-ai-usage|tiny rounding on the chip|One-line meters at)[^*]*\*/\s*#custom-ai-usage\b[^{}]*\{[^}]*\}"
    r"(?:\s*#custom-ai-usage\b[^{}]*\{[^}]*\})*",
    re.S,
)


def strip_jsonc(text: str) -> str:
    out: list[str] = []
    i = 0
    n = len(text)
    in_str = False
    escape = False
    while i < n:
        ch = text[i]
        nxt = text[i + 1] if i + 1 < n else ""
        if in_str:
            out.append(ch)
            if escape:
                escape = False
            elif ch == "\\":
                escape = True
            elif ch == '"':
                in_str = False
            i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
            continue
        if ch == "/" and nxt == "/":
            while i < n and text[i] not in "\n":
                i += 1
            continue
        if ch == "/" and nxt == "*":
            i += 2
            while i < n - 1 and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i = min(n, i + 2)
            continue
        if ch in "}]":
            # Drop a trailing comma here, where a `,}` inside a string is safe.
            last = len(out) - 1
            while last >= 0 and out[last].isspace():
                last -= 1
            if last >= 0 and out[last] == ",":
                del out[last]
        out.append(ch)
        i += 1
    return "".join(out)


def parse_jsonc(raw: str) -> dict:
    try:
        data = json.loads(raw)
    except json.JSONDecodeError:
        data = json.loads(strip_jsonc(raw))
    if not isinstance(data, dict):
        raise ValueError("expected JSON object")
    return data


def pick_signal(data: dict, raw: str) -> int:
    """Signal for custom/ai-usage.

    Reuse the module's current slot so re-installs do not churn the number the
    CLI pokes; otherwise take the first free one from 11.
    """
    current = data.get(MODULE_ID)
    if isinstance(current, dict):
        sig = current.get("signal")
        if isinstance(sig, int) and not isinstance(sig, bool) and 11 <= sig < 31:
            return sig
    taken = {int(x) for x in re.findall(r'"signal"\s*:\s*(\d+)', raw)}
    sig = 11
    while sig in taken and sig < 31:
        sig += 1
    return sig


def _next_backup(target: Path) -> Path:
    base = target.with_name(f"{target.name}.bak.{int(time.time())}")
    backup = base
    suffix = 1
    while backup.exists():
        backup = base.with_name(f"{base.name}.{suffix}")
        suffix += 1
    return backup


def _report(path: Path, exc: Exception) -> None:
    detail = getattr(exc, "strerror", None) or str(exc)
    print(f"{path}: {detail}", file=sys.stderr)


def write_if_changed(
    path: Path, content: str, *, dry_run: bool = False, check: bool = False
) -> bool:
    """Atomically replace path when content differs; back up the old file first.

    Symlinks are resolved so dotfile-manager links survive the replace.
    """
    target = path.resolve()
    try:
        previous = target.read_text(encoding="utf-8")
    except FileNotFoundError:
        previous = None
    if previous == content:
        return False
    if check:
        print(f"out of date: {target}")
        return True
    if dry_run:
        print(f"would update {target}")
        return True
    backup: Path | None = None
    if previous is not None:
        mode_bits = stat.S_IMODE(target.stat().st_mode)
        backup = _next_backup(target)
        shutil.copy2(target, backup)
    else:
        mode_bits = 0o644
    fd, tmp_name = tempfile.mkstemp(
        prefix=f".{target.name}.", suffix=".tmp", dir=str(target.parent)
    )
    tmp = Path(tmp_name)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(tmp, mode_bits)
        os.replace(tmp, target)
    except BaseException:
        try:
            tmp.unlink()
        except OSError:
            pass
        raise
    print(f"updated {target}")
    if backup is not None:
        print(f"backup {backup}")
    return True


def _join_css(before: str, after: str) -> str:
    before = before.rstrip()
    after = after.lstrip()
    if before and after:
        return before + "\n\n" + after
    if before:
        return before + "\n"
    if after:
        return after if after.endswith("\n") else after + "\n"
    return ""


def merge_css(existing: str, snippet: str) -> str:
    if not snippet or snippet in existing:
        return existing
    match = MANAGED_CSS_BLOCK.search(existing)
    if match:
        before = existing[: match.start()].rstrip()
        after = existing[match.end() :].lstrip()
        if before and after:
            return before + "\n\n" + snippet + "\n\n" + after
        if before:
            return before + "\n\n" + snippet + "\n"
        if after:
            return snippet + "\n\n" + after
        return snippet + "\n"
    stripped = existing.rstrip()
    if stripped:
        return stripped + "\n\n" + snippet + "\n"
    return snippet + "\n"


def remove_css(existing: str, snippet: str) -> str:
    text = existing
    if not snippet:
        return text
    while snippet in text:
        index = text.index(snippet)
        text = _join_css(text[:index], text[index + len(snippet) :])
    return text


def merge_config(data: dict, raw: str, bin_path: str) -> int:
    mods = data.get("modules-right")
    if not isinstance(mods, list):
        raise ValueError("modules-right missing")
    if MODULE_ID not in mods:
        if "bluetooth" in mods:
            mods.insert(mods.index("bluetooth"), MODULE_ID)
        elif "group/tray-expander" in mods:
            mods.insert(mods.index("group/tray-expander") + 1, MODULE_ID)
        else:
            mods.append(MODULE_ID)
    sig = pick_signal(data, raw)
    data[MODULE_ID] = {
        "exec": f"{bin_path} waybar",
        "return-type": "json",
        "interval": 60,
        "signal": sig,
        "tooltip": True,
        "escape": False,
        "exec-on-event": False,
        "format": "{}",
        # cycle/identity poke Waybar themselves: `pkill -RTMIN+N` is not a
        # signal procps-ng accepts, so the shell form never refreshed the chip.
        "on-scroll-up": f"{bin_path} cycle next",
        "on-scroll-down": f"{bin_path} cycle prev",
        "on-click": f"{bin_path} cycle next",
        "on-click-right": f"{bin_path} identity next",
    }
    return sig


def strip_usage_refs(data: dict) -> bool:
    changed = False
    if MODULE_ID in data:
        del data[MODULE_ID]
        changed = True
    lists: list[list] = []
    for key in MODULE_LISTS:
        value = data.get(key)
        if isinstance(value, list):
            lists.append(value)
    for key, value in data.items():
        if key.startswith("group/") and isinstance(value, dict):
            mods = value.get("modules")
            if isinstance(mods, list):
                lists.append(mods)
    for mods in lists:
        if any(item == MODULE_ID for item in mods):
            mods[:] = [item for item in mods if item != MODULE_ID]
            changed = True
    return changed


def cmd_install(args: argparse.Namespace) -> int:
    errors = 0
    dirty = False
    config_path = Path(args.config)
    css_path = Path(args.css)
    snippet_path = Path(args.snippet)

    try:
        raw = config_path.read_text(encoding="utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        _report(config_path, exc)
        errors += 1
    else:
        try:
            data = parse_jsonc(raw)
            merge_config(data, raw, args.bin)
        except json.JSONDecodeError as exc:
            print(f"{config_path}: invalid JSON: {exc}", file=sys.stderr)
            errors += 1
        except ValueError as exc:
            print(f"{config_path}: {exc}", file=sys.stderr)
            errors += 1
        else:
            content = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
            if write_if_changed(
                config_path, content, dry_run=args.dry_run, check=args.check
            ):
                dirty = True

    try:
        snippet = snippet_path.read_text(encoding="utf-8").strip()
    except (OSError, UnicodeDecodeError) as exc:
        _report(snippet_path, exc)
        errors += 1
    else:
        try:
            existing = css_path.read_text(encoding="utf-8") if css_path.exists() else ""
        except (OSError, UnicodeDecodeError) as exc:
            _report(css_path, exc)
            errors += 1
        else:
            merged = merge_css(existing, snippet)
            if write_if_changed(
                css_path, merged, dry_run=args.dry_run, check=args.check
            ):
                dirty = True

    if errors:
        return 1
    if args.check and dirty:
        return 1
    return 0


def cmd_remove(args: argparse.Namespace) -> int:
    errors = 0
    config_path = Path(args.config)
    css_path = Path(args.css)
    snippet_path = Path(args.snippet)
    hypr_path = Path(args.hyprland)

    if config_path.exists():
        try:
            data = parse_jsonc(config_path.read_text(encoding="utf-8"))
        except (OSError, UnicodeDecodeError) as exc:
            _report(config_path, exc)
            errors += 1
        except json.JSONDecodeError as exc:
            print(f"{config_path}: invalid JSON: {exc}", file=sys.stderr)
            errors += 1
        except ValueError as exc:
            print(f"{config_path}: {exc}", file=sys.stderr)
            errors += 1
        else:
            if strip_usage_refs(data):
                content = json.dumps(data, indent=2, ensure_ascii=False) + "\n"
                write_if_changed(config_path, content, dry_run=args.dry_run)

    try:
        snippet = snippet_path.read_text(encoding="utf-8").strip()
    except (OSError, UnicodeDecodeError) as exc:
        _report(snippet_path, exc)
        errors += 1
    else:
        if css_path.exists():
            try:
                existing = css_path.read_text(encoding="utf-8")
            except (OSError, UnicodeDecodeError) as exc:
                _report(css_path, exc)
                errors += 1
            else:
                updated = remove_css(existing, snippet)
                if updated != existing:
                    write_if_changed(css_path, updated, dry_run=args.dry_run)
                if "#custom-ai-usage" in updated:
                    print(f"edit {css_path} and delete the #custom-ai-usage rules")

    if hypr_path.exists():
        try:
            existing_hypr = hypr_path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError) as exc:
            _report(hypr_path, exc)
            errors += 1
        else:
            lines = existing_hypr.splitlines(keepends=True)
            kept = [
                line
                for line in lines
                if "hypr/ai-usage.conf" not in line
                and line.strip() != "# omarchy-usage-tray"
            ]
            if kept != lines:
                write_if_changed(hypr_path, "".join(kept), dry_run=args.dry_run)

    return 1 if errors else 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="merge_waybar.py",
        description="Merge or remove the custom/ai-usage Waybar integration.",
        allow_abbrev=False,
    )
    sub = parser.add_subparsers(dest="command", required=True)

    install = sub.add_parser("install", allow_abbrev=False)
    install.add_argument("--config", required=True)
    install.add_argument("--css", required=True)
    install.add_argument("--snippet", required=True)
    install.add_argument("--bin", required=True)
    mode = install.add_mutually_exclusive_group()
    mode.add_argument("--dry-run", action="store_true")
    mode.add_argument("--check", action="store_true")
    install.set_defaults(func=cmd_install)

    remove = sub.add_parser("remove", allow_abbrev=False)
    remove.add_argument("--config", required=True)
    remove.add_argument("--css", required=True)
    remove.add_argument("--snippet", required=True)
    remove.add_argument("--hyprland", required=True)
    remove.add_argument("--dry-run", action="store_true")
    remove.set_defaults(func=cmd_remove)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    try:
        return args.func(args)
    except OSError as exc:
        print(f"merge_waybar.py: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
