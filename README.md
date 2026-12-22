# omarchy-usage-tray

Waybar chip for Omarchy: Codex, OpenCode Go, MiniMax, Google, Anthropic,
omp pass, Mistral, OpenDesign, and Vercel usage.
Left-click or scroll to cycle providers; right-click is a no-op.

Current release: **1.21.0** (`ai-usage --version`).

Every usage meter except Mistral's, OpenDesign's, and Vercel's comes from
`omp usage --provider <id> --json` — the native CLIs (such as codex) are not
required, because OMP meters those same subscriptions from its auth store.
Mistral's spend is a ledger of what OMP spent, metered against the API budget
and Vibe allowance that Mistral's billing API reports (see
[Mistral spend](#mistral-spend)).
OpenDesign's API keys cannot read their quota, so the chip signs in to each
OpenDesign account with the official `vela` CLI and reads the Coding Plan from
the account API (see [OpenDesign Coding Plan](#opendesign-coding-plan)).
The chip only scopes to authed, metered providers (status ok or a numeric
window — see `_provider_usable`): a provider that cannot show a real number
drops out of the cycle instead of rendering an invented zero.

**Wiki:** [Devin wiki](https://app.devin.ai/org/veigapunk/wiki/VeigaPunk/omarchy-usage-tray?branch=main)

## Providers

Every provider below is metered on every probe, from `omp usage --json` (or,
for Mistral, OMP's transcripts, for OpenDesign, its account API, and for
Vercel, the Vercel CLI and AI Gateway REST API), and the chip renders
whichever one is selected.

| Logo | Provider | Windows the chip shows | Source |
|---|---|---|---|
| `C` | Codex | Weekly 7-day, hottest account | `omp usage --provider openai-codex --json` |
| `O` | OpenCode Go | Rolling 5-hour, weekly, monthly, per key | `omp usage --provider opencode-go --json` |
| `M` | MiniMax | 7-day, 5-hour, hottest account | `omp usage --provider minimax-code --json` |
| `g` | Google | Gemini weekly + 5-hour, shared Claude & GPT pools, hottest account | `omp usage --provider google-antigravity --json` |
| `A` | Anthropic | One meter per account, filled to its binding window: 5-hour, weekly 7-day, or a per-model weekly cap (e.g. Fable) | `omp usage --provider anthropic --json` |
| `P` | omp pass | 5-hour, weekly, hottest account | `omp usage --provider stencil --json` |
| `ⓜ` | Mistral | API budget meter, Vibe allowance meter, month-to-date spend (USD, OMP catalog prices); without billing data, an optional monthly budget meter, full when the key OMP uses is exhausted | OMP session transcripts + `models.yml` / auth store; key verdicts and billing (`/v1/billing/budget`, `/v1/billing/subscription`) from `omp-mistral-key --check` |
| `◇` | OpenDesign | One meter per account, filled to its binding Coding Plan window (5-hour or weekly credits); wallet balance | `ai-usage login amr` (`vela login`) + `amr-api.open-design.ai` billing preflight |
| `▲` | Vercel | Included credit, Spend budget, Token Pass 5-hour + monthly, AI Gateway spend by model | Vercel CLI billing (`vercel billing usage`, `vercel billing budgets inspect`) + AI Gateway REST (`/v1/credits`, `/v1/report` with `/ai-gateway/requests/list` fallback) |

Missing data is never invented: a window the provider did not answer renders as
`—`, and a provider that cannot be reached keeps its last good meters and shows
the bounded reason instead.

### Google shared pools

The Google Antigravity account carries four quota pools: Gemini weekly, Gemini
rolling 5-hour, and the shared third-party pools (Claude & GPT) on the same
two windows. OMP reports each shared pool once per backing model under one
`sharedGroup`, so the chip dedupes them and keeps the highest reading — one
quota, never a sum. The compact bars show the Gemini weekly average and the
hottest account; the tooltip shows the four pool averages and each account's
binding pool. `g` is the logo; right-click is a no-op because the credential
lives in OMP's auth store with no local file to flip.

### Anthropic model caps

The Claude subscription carries two shared, account-wide walls — a rolling
5-hour window and the weekly window — plus one weekly cap per model family
(Fable, Opus, Sonnet, …). A cap is not a slice of the wall: it reads and blocks
only its own model family, but an exhausted cap still binds its account's
meter, so the chip warns while the shared walls read idle. The chip shows one
meter per Claude account, left to right in OMP's credential order, each filled
to the window that binds that account: an exhausted account next to an idle one
reads as a full bar and an empty bar, not a half-full average. An account OMP
lists without usage stays on the chip as `—`. The tooltip keeps the shared
weekly and 5-hour averages, one row per model cap, the hottest account, and
numbered account rows that match the meters left to right. Pay-as-you-go
Extra Usage is reported in dollars, not a rate window, so it is not metered.
`A` is the logo; right-click is a no-op because the credential lives in OMP's
auth store with no local file to flip.

### omp pass

omp pass reports one shared weekly window and one rolling 5-hour window per
account. The chip shows the average weekly meter and the hottest account, and
the tooltip lists both averages, the hottest account, and a numbered row per
account at the window that binds it. `P` is the logo; right-click is a no-op
because the credentials live in OMP's auth store.

### Mistral spend

Mistral API keys cannot read their own spend: `/v1` has no usage route, chat
responses carry only per-minute rate-limit headers, and the console's per-model
usage sits behind a browser session. Spend is therefore a ledger of what OMP
spent. Mistral's billing API does report how much of each monthly budget is
used (see below), but not what it was spent on.

Mistral bills per calendar month, so the chip meters what OMP spent this UTC
month: the probe sums `usage.cost.total` (OMP's catalog price estimate, in USD)
and tokens of every `provider: mistral` reply in
`~/.omp/agent/sessions/**/*.jsonl`. It reads the transcripts incrementally
through `~/.cache/ai-usage/mistral-ledger.json`, which stores each file's read
offset so only appended or replaced transcripts are read, and counts each reply
once by response id. A reply read from a transcript that OMP later deletes or
garbage-collects stays counted until its UTC month ends, so pruning sessions
does not lower the month's spend. Spend forgotten that way before 1.15.0 cannot
be recovered. The probe checks that a key is wired into OMP (`MISTRAL_API_KEY`,
a `providers.mistral.apiKey` entry in `models.yml`, or a stored `mistral`
credential) without reading the key. Override the OMP directory with
`AI_USAGE_OMP_AGENT_DIR`.

The chip renders `ⓜ $1.50`: spend so far this month. Set
`AI_USAGE_MISTRAL_MONTHLY_BUDGET` to your workspace's monthly spend limit (USD;
e.g. `165` for a $165/month limit) to add a meter against it, e.g.
`ⓜ ▬ $1.50`, with `$1.50 of $165 · resets in …` in the tooltip. The limit
resets with each calendar month. The tooltip lists the month's totals (spend,
tokens, replies, today's spend) and spend per model, costliest first.

The only authoritative sign of a spent budget is Mistral refusing requests: an
exhausted key answers chat requests with HTTP 402
`billing_vibe_budget_exhausted` ("Vibe budget exhausted.") while
`GET /v1/models` still answers 200, which is why a key check based on
`/v1/models` alone reported the key as valid. The host's key resolver,
`omp-mistral-key` (optional; `~/.local/bin/omp-mistral-key`, overridable with
`AI_USAGE_MISTRAL_KEY_RESOLVER`), runs as `omp-mistral-key --check` on each
probe and records one verdict per key in
`$XDG_STATE_HOME/omp-mistral-key/status.json` (default
`~/.local/state/omp-mistral-key/status.json`): `valid`, `exhausted` (402),
`rejected` (401/403), `unverified`, `unreachable`, or `unchecked`, plus the
slot OMP uses — the first key Mistral does not reject, so an exhausted key can
still be the one in use. The chip reads only that record, never the keys.

When the key OMP uses is exhausted, the meter reads full and critical
regardless of the ledger figure, with or without a budget set, the reason reads
`budget_exhausted`, and the tooltip says the budget is exhausted. The tooltip
lists each key by slot, role (primary or fallback), and last four characters
with its verdict; an exhausted key reads 100%. Without the resolver or its
record the meter is the ledger alone.

#### API budget and Vibe allowance

Mistral bills an organization's API use and its Vibe use (the official
`vibe` client) against two separate monthly budgets, so a key whose API budget
is spent (HTTP 402 on chat requests) can still serve through Vibe. With
`omp-mistral-key --check`, the resolver also reads
`GET /v1/billing/subscription` (plan) and `GET /v1/billing/budget` (`api_budget`
and `vibe_budget`: used percentage, budget in USD, reset date) for each key —
the same endpoints official Vibe reads — and records them in each key's
`billing`, with a `vibe_status` of `ok`, `exhausted`, or `unknown`. When that
record is present:

- The `monthly` window becomes **API budget**: Mistral's used percentage (it
  wins over the ledger estimate and `AI_USAGE_MISTRAL_MONTHLY_BUDGET`), the
  ledger spend against the API budget, and Mistral's reset date.
- A second window, **Vibe allowance** (`vibe-monthly`), meters the Vibe
  budget. The key in use supplies both, else the first key that has them.
- The chip reads `ⓜ <API meter> <Vibe meter> $1.10`. Warning and critical
  colors still follow the API meter.
- Key rows show both verdicts, e.g. `API exhausted · Vibe ok · in use`.
- The plan shows Mistral's plan name, e.g. `EDU · OMP ledger`.
- When the API budget of the key in use is spent but a key is still Vibe-ok,
  the reason stays `budget_exhausted` and the tooltip says the API budget is
  spent (HTTP 402) while the official Vibe client still serves, with the Vibe
  allowance's used percentage and reset date.

Limits: requests made outside OMP are not seen, and the cost is OMP's price
estimate, not Mistral's invoice. Right-click is a no-op.

### OpenDesign Coding Plan

OpenDesign `sk-amr-` API keys have no usage endpoint
([nexu-io/open-design#8674](https://github.com/nexu-io/open-design/issues/8674)),
so `omp usage` lists them under `accountsWithoutUsage`. The quota lives on the
account instead, and the account API needs a sign-in.

Install the official CLI once with `npm install -g @powerformer/vela-cli`, then
run `ai-usage login amr` once per OpenDesign account. It runs `vela login`,
which prints a URL and a code and opens the browser; approve while signed in to
that account. Re-running it for the same account replaces that account's slot.
The meter is per account, not per key: keys created under one account share
its plan.

Each sign-in is stored as `~/.config/ai-usage/amr/<n>/config.json` (0600). The
`vela_ctrl_` control key in it can read workspace and billing data and cannot
yet be revoked from the console
([#8870](https://github.com/nexu-io/open-design/issues/8870)). Delete a slot
directory to drop that account.

The probe reads `/api/v1/workspaces` to pick the personal workspace, then
`/api/v1/workspaces/{id}/billing/preflight` for each window's used vs. limit
credits — the same numbers as the console. Go plans have 5-hour and weekly
windows; Plus, Pro and Max only weekly.

The chip shows one slot per account in slot order, e.g. `◇ ▭ ▭ $4.00 —`: a meter
for each plan account filled to its binding window, the wallet in dollars for
a wallet-only account, and `—` for an account whose sign-in expired. The
tooltip shows the weekly and 5-hour averages, the hottest account, the wallet
total, and rows numbered by slot with the tier, binding window, and wallet, or
an error such as `login expired`. If any account fails, the hottest account and
the wallet total are withheld instead of understated. When at least one account
still reports, the reason reads `partial_usage`.

The meters refresh with the 5-minute probe. Override the slot directory with
`AI_USAGE_AMR_DIR`, the `vela` binary with `AI_USAGE_VELA_BIN`, and the API
base URL with `AI_USAGE_AMR_API_URL`. Right-click is a no-op.

### Vercel spend

Vercel's CLI holds the session (`~/.local/share/com.vercel.cli/auth.json`, with
its own refresh token), so the probe runs `vercel billing usage --json` and
`vercel billing budgets inspect --json` for the included monthly credit, the
team's Spend Management budget, and the cycle's total bill.

An AI Gateway API key unlocks the AI Gateway API. It is resolved in this order:
`AI_USAGE_VERCEL_GATEWAY_KEY`, `AI_GATEWAY_API_KEY`, or OMP's stored
`vercel-ai-gateway` api_key credential in `~/.omp/agent/agent.db`. The tray
never prints or caches the key. With it, the probe calls
`GET https://ai-gateway.vercel.sh/v1/credits`: the Token Pass 5-hour window
(used/limit of the fixed 5-hour window, with its reset time), the Token Pass
monthly allowance (granted minus remaining, with its reset time), and the AI
Gateway credit balance (negative balances are recorded and shown).

`GET https://ai-gateway.vercel.sh/v1/report?start_date=YYYY-MM-DD&end_date=YYYY-MM-DD&group_by=model`
returns AI Gateway spend per model: cost, request count, and tokens. When that
endpoint is unavailable — for example HTTP 402 `insufficient_funds` with no
positive AI Gateway credit balance, or 403 on an ineligible plan — the meter
falls back to the team's AI Gateway requests list,
`GET https://api.vercel.com/ai-gateway/requests/list` with the CLI token and
team id, paginated by `nextCursor` and aggregated per model (cost, requests,
errors, tokens). The tray reads the CLI auth file and config for this fallback
but never prints or caches the token.

The chip shows `▲` followed by a meter for the included credit, a meter for the
Spend budget, a meter for the Token Pass 5-hour window when present, and the
cycle total in dollars, e.g. `▲ ▭ ▭ ▭ $25.04`. The Token Pass windows also drive
the warn/critical thresholds (`>=80%` warn, `>=95%` critical). The budget covers
on-demand charges after the included credit, so it stays at zero until the
credit is spent — it is what caps the bill, not what tracks it.

The `Included credit` window counts the cycle's platform usage plus the AI
Gateway spend (the model costs from `/v1/report` or the requests list) and
shows the remaining amount (`$X.XX left`).

The tooltip lists every window (`Included credit`, `Spend budget`,
`Token Pass 5-hour`, `Token Pass month`, `Cycle total`) with its reset, then an
AI Gateway block that leads with
`AI Gateway credit <balance> · <lifetime> used` from `/v1/credits` `balance`
and `total_used` (negative balances are recorded and shown), followed by
`AI Gateway models`: one line per model (capped at six) with cost,
request count, and tokens, ending with a muted source line
`via gateway /v1/report` or `via gateway requests list`, or
`AI Gateway models: <reason>` when unavailable (e.g. `no_key`, `no_credits`,
`network`). A cycle with no gateway requests reads `no usage this cycle`, and a
refused credits call reads `AI Gateway credit: <reason>`. The requests list is
paged to its end; if that takes longer than 60 seconds the source line says how
many requests were counted and the reason reads `partial_usage`, because the
spend and the `Included credit` figure are then lower bounds. The TUI dashboard
shows the same model lines after the limits block.

Overrides: `AI_USAGE_VERCEL_GATEWAY_KEY`, `AI_GATEWAY_API_KEY`,
`AI_USAGE_VERCEL_TOKEN`, `AI_USAGE_VERCEL_TEAM_ID`,
`AI_USAGE_VERCEL_GATEWAY_URL` (default `https://ai-gateway.vercel.sh`),
`AI_USAGE_VERCEL_API_URL` (default `https://api.vercel.com`),
`AI_USAGE_VERCEL_AUTH_FILE`, `AI_USAGE_VERCEL_CONFIG_FILE`,
`AI_USAGE_VERCEL_BIN`, and `AI_USAGE_VERCEL_SCOPE` (passed to the CLI as
`--scope`). Missing key or endpoint failures never break the billing windows:
the meter keeps `status ok` and shows the bounded reason in the tooltip. A
machine with no Vercel CLI or no signed-in session keeps its last good meters
and reports `no_cli` or `no_credentials` in the tooltip.

## Install

Quattro bar:

```bash
omarchy plugin add https://github.com/VeigaPunk/omarchy-usage-tray.git --enable
```

The plugin refreshes its own meters: its service runs `ai-usage refresh` when
the shell loads it and every 5 minutes after, writing the cache the chip
renders, so a Quattro install needs no installer and no systemd timer. `omp`
must be on `PATH` and signed in to the providers you want metered.

Waybar on this machine. The installer edits `~/.config/waybar/` only after you run it, and it backs up each file it changes first (the config is rewritten as plain JSON, so its comments survive only in the backup). It does not write under `~/.local/share/omarchy`.

```bash
git clone https://github.com/VeigaPunk/omarchy-usage-tray.git
cd omarchy-usage-tray
./install.sh
```

Re-run `./install.sh` from the checkout to update; a run with nothing to change
writes nothing. `./install.sh --dry-run` prints what a run would do, `--check`
exits 1 when the install is missing or out of date, and `--uninstall` runs
`./uninstall.sh`. Both scripts honour `XDG_CONFIG_HOME` for the Waybar,
Hyprland, systemd, and `ai-usage/env` paths below.

Dependencies: Python 3.11 or newer, `omp` on `PATH` for the meters, and either the Omarchy Quattro shell or Waybar. `vela` is needed only to sign in to OpenDesign. The Waybar install's refresh timer is a systemd user unit; Quattro needs none. No sudo.

## Remove

```bash
./uninstall.sh
omarchy plugin remove io.github.veigapunk.usage-tray
```

`./uninstall.sh` stops `ai-usage.timer`, deletes the user units, and drops the `custom/ai-usage` Waybar module, its unedited CSS rules, and the Hyprland rule, backing up each file it changes (`--dry-run` only prints the changes). It leaves `~/.config/ai-usage/env` and the OpenDesign sign-ins in `~/.config/ai-usage/amr` alone; delete that directory to remove them. If you edited the `#custom-ai-usage` rules in `~/.config/waybar/style.css`, it leaves them for you to delete. `omarchy plugin remove` disables the Quattro widget and its refresh service before deleting the checkout; the cache in `~/.cache/ai-usage/` stays until you delete it.

## What it does

- Writes into `~/.config/waybar/` (backs up first). Never touches `~/.local/share/omarchy/`.
- Symlinks `~/.local/bin/ai-usage` and points the Waybar module at that symlink
  (not at the checkout), so the chip survives moving the repo
- Enables a user systemd timer (5 minutes); machine-local probe knobs live in
  `~/.config/ai-usage/env`, which the installer never overwrites
- Reads each provider from the source listed under [Providers](#providers)
- Floats the TUI on Hyprland like other Omarchy TUIs

## Clicks

| Gesture | Action |
|---|---|
| Left-click | Next provider |
| Right-click | No-op |
| Scroll | Cycle providers |

Click and scroll change the chip immediately: `cycle` signals Waybar
itself. The 60s interval is only a safety net, so the chart can
never sit on a stale provider.

Quattro's bar paints plain text, so its widget reads `ai-usage waybar --plain`:
the same chip and tooltip with meters drawn as `━━━───` instead of filled
backgrounds, and the bar's urgent color at 95%.

Multi-account providers report one snapshot per stored credential. The chip
shows an average followed by the hottest account (Anthropic and OpenDesign:
one meter per account). Hover for aligned visual meters, whole percentages,
and short reset countdowns (`2d 14h`, `45m`).
Multi-account rows focus on each snapshot's binding window; fetch ages appear
only when stale, and missing/disabled credentials remain explicit. The account
count appears once in the header unless a window has fewer reports. OMP exposes
no stable account identity, so rows stay anonymous by design.

OpenCode Go meters three windows per key: rolling 5-hour, weekly, and monthly.
Monthly anchors on the subscription anniversary, so a key can sit at its
monthly cap while the weekly window still reads empty — the hottest-account
slot tracks whichever window is closest to its limit. A red underline warns
at 95% without dimming the label. New OMP keys are included automatically on
the next probe; run `ai-usage probe opencode-go` to refresh immediately.
`O` is the logo; right-click there is a no-op because OMP already rotates
those keys per request.

Right-click is a no-op for every provider: OMP owns the credentials (and
rotates OpenCode Go keys per request), and OpenDesign's sign-ins live in the
tray's own slots and are all metered at once, so there is no identity for the
chip to flip. Right-click stays wired to `ai-usage identity next`, which prints
`<provider>: no identity cycle configured`.

## Commands

`ai-usage --help` lists the subcommands. `probe` (one provider, or the whole
roster), `refresh`, and `login` exit 0 when at least one provider they probed
answered, 3 when none did (the printed line and the tooltip carry the reason,
and the last good meters stay), 1 on an error, and 2 on a usage error. Each
reading is saved as it lands, under a lock beside the cache
(`~/.cache/ai-usage/status.json.lock`), so probes, clicks, and the TUI can run
at the same time.

## Configuration

`~/.config/ai-usage/env` (created on first install, never overwritten) is the
service environment for the 5-minute probe:

```ini
#AI_USAGE_OMP_BIN=/home/you/.local/bin/omp
#AI_USAGE_MISTRAL_MONTHLY_BUDGET=165
#AI_USAGE_AMR_DIR=/home/you/.config/ai-usage/amr
#AI_USAGE_VERCEL_BIN=/home/you/.local/share/fnm/aliases/default/bin/vercel
#AI_USAGE_VERCEL_SCOPE=your-team-slug
# Vercel AI Gateway key for Token Pass windows and per-model spend
# (defaults to AI_GATEWAY_API_KEY or OMP's stored vercel-ai-gateway credential).
#AI_USAGE_VERCEL_GATEWAY_KEY=
# Vercel API token and team id for the requests-list fallback
# (defaults to ~/.local/share/com.vercel.cli/auth.json and currentTeam).
#AI_USAGE_VERCEL_TOKEN=
#AI_USAGE_VERCEL_TEAM_ID=
```

Values are literal — systemd expands nothing inside the file. The same
`AI_USAGE_*` variables work when set in your shell for one-off runs.

### Provider roster

By default every provider above is probed and cycled. An installation can opt in
to a subset — the models actually authed on that machine — so the probe skips
subscriptions nobody uses and the chip cycles only through providers that can
show a number.

`AI_USAGE_PROVIDERS` takes a comma and/or whitespace separated id list
(`AI_USAGE_PROVIDERS="codex opencode-go"`) and wins when set, so a shell can narrow a
one-off run; it also works from `~/.config/ai-usage/env` to scope the timer.
Otherwise the roster comes from `~/.config/ai-usage/providers`, one id per line,
with `#` comments and blank lines skipped:

```
# authed on this machine
codex
opencode-go
google
```

`AI_USAGE_PROVIDERS_FILE` overrides that path (the tests point it at a temp
file). With neither source set — or with a roster that names no known provider —
all 9 providers stay active, so the default behaviour is unchanged. An unknown
id prints one warning line to stderr (`ai-usage: unknown provider in roster:
<id>`, once per run) and is skipped; it never fails a probe.

The roster scopes the defaults: `probe` / `refresh` with no id, the click and
scroll cycle, the TUI chip row and its number keys, and the provider the chip
falls back to when the selected one has no usable record. Nothing named
explicitly is restricted — `ai-usage probe google` and `ai-usage select google`
both work while `google` is off the roster, and the chip renders that selection as soon
as a record for it exists.

To add a provider you have just authed, add a line to
`~/.config/ai-usage/providers`. The systemd timer picks it up on its next run
(5 minutes), or run `ai-usage probe` to fetch it immediately.
An existing `~/.config/ai-usage/providers` must list `amr` for the chip to
cycle to OpenDesign.

## Tests

```bash
tests/run.sh              # every tests/test-*.sh, in parallel
tests/run.sh vercel amr   # only these
JOBS=2 tests/run.sh       # fewer at once
```

The tests use stub CLIs, loopback servers, and temporary homes: no provider, no
credential, and no installed file is touched. They need `jq`. CI runs the same
command and ShellCheck on every push to `main` and every pull request.
