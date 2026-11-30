# macOS Health Agent

A small, honest health agent for one Mac: **deterministic checks** produce
facts, **a bounded AI pass** interprets them, and **silence means healthy**.

Built for your Mac — no dashboard, no daemon you cannot read, no `curl | bash`.
Every check is a shell command with an ID, a pass condition and an exit code,
so it works offline, in cron, and without an API key. The agent layer is
optional and costs a bounded number of tokens.

```text
 stage 1  bin/daily-check.sh    read-only · no sudo · ~20 s · JSON + log · exit 0/1/2/3
              │
              ├─► bin/status-report.sh   user-facing page: security, backup, performance,
              │                          health score, delta since last run, actions
              │         └─► html/         every page in one site: index, the report, the docs
              │
 stage 2  bin/daily-run.sh → vibe -p prompts/daily-agent.md
              judgement · ≤2 searches · ≤4 bash calls · 15 turns · 400k tokens
              └─► reports/YYYY-MM-DD.md · state/daily-agent.json · one notification
```

## Quick start

```bash
./install.sh          # checks requirements (macOS, jq, python3), sets up local/ + config.json
./run.command         # then use the menu
```

Requirements to **run** the agent: **macOS**, `/bin/bash` (system 3.2), `jq`,
`python3`. Nothing else — `git` is only needed to *develop* it
(`./install.sh --check --dev`), `vibe` only for stage 2 analysis, and Homebrew
only for the update checks (they report unverified without it). `./install.sh
--check` verifies without changing anything.

```bash
git clone <this-repo> ~/mac-health && cd ~/mac-health
cp -r local.example local          # your Mac's data lives here, gitignored
./run.command                      # double-click it too; same menu
```

Stage 2 additionally needs the [Vibe](https://docs.mistral.ai/vibe/code/overview)
CLI and an API key.

Prefer the shell:

```bash
./run.command status     # the report (~20 s)
./run.command site       # open html/index.html: every page, report and doc
./run.command check      # raw stage 1, every check printed
./run.command full       # stage 1 + AI analysis, unattended
```

## What is in the box

| File | Role |
|---|---|
| `run.command` | Double-clickable menu over everything below. No dependencies, bash 3.2. |
| `bin/lib-config.sh` | Shared config loader: `config.json` (gitignored) with env > file > default precedence |
| `bin/effective-config.sh` | Prints the resolved configuration; validates `config.json` |
| `config.example.json` | The commented template — copy it to `config.json` to configure |
| `bin/daily-check.sh` | Stage 1: 63 read-only checks over security, updates, vulnerabilities, hardware, backup, services, config drift → `reports/checks-<stamp>.json` |
| `bin/status-report.sh` | Renders stage 1 for a human: four blocks, health score, delta, checklist progress, actions with severities |
| `bin/daily-run.sh` | The scheduled entry point: stage 1, then stage 2 under a token budget |
| `bin/notify.sh` | One macOS notification, five lines at most |
| `prompts/daily-agent.md` | Stage 2 instructions: triage, diff, bounded research, notify-or-stay-silent |
| `docs/daily-agent.md` | The spec: architecture, the full check table, thresholds, severity, how the checklist evolves |
| `docs/checks.md` | The plain-language list of all checks — **generated** by `bin/list-checks.sh` from the spec, never edited by hand |
| `bin/list-checks.sh` | Regenerates `docs/checks.md` from `docs/daily-agent.md` §5 and cross-checks IDs against `bin/daily-check.sh` |
| `bin/bench-models.sh` | Runs stage 2 once per model on identical input and prints the cost/quality table below — a measurement, not a hand-kept list |
| `bin/retention.sh` | GFS rotation of `reports/`: daily, weekly and monthly windows plus every year kept forever |
| `bin/build-html.sh` | Builds the whole site under `html/`: `index.html`, one page per tracked doc, the report pages |
| `bin/help.sh` | Builds `html/` and opens it (menu option 8); renders a single file on request |
| `bin/render-md.sh` | The Markdown → single-file HTML renderer behind every doc page: theme, link map, back-link to the index |
| `bin/theme.sh` | Palette for every page: `l`/`d`/`a`, saved in `config.json` and re-rendered across `html/` |
| `.vibe/skills/improve-mac-health/SKILL.md` | The Vibe skill menu option 4 loads: how to turn the report into a plan, split safe fixes from `sudo` ones, verify, and record what changed |
| `bin/release.sh` | Release preflight (read-only) plus the user-gated `--propose` / `--execute` steps |
| `docs/prior-art.md` | What other Mac audit projects do, what is taken, what is rejected and why |
| `docs/dns-providers.md` | The resolver catalogue behind SEC-14: which public DNS providers filter malware/phishing, with the source for every entry |
| `dns-providers.yaml` | The same catalogue as data — the one file contributors edit; `bin/dns-classify.py` reads it and T-53 keeps it in sync with the document |
| `local.example/` | Templates for `local/`: machine profile, maintenance log, preferences, hardening checklist |
| `runbooks/` | Symptom → diagnose → fix → verify → rollback procedures |

Exit codes are the same everywhere: **0** all green, **1** warnings, **2**
failures (P0/P1), **3** the checks themselves could not run. Use them as a gate;
use the report for humans.

## The menu

`./run.command` with no argument opens the menu, grouped by who is asking:
**everyday** (you), **admin** (maintenance) and **developer** (working on the
agent itself). Option 8 renders this README as `html/help.html` and opens it,
so the help and the documentation are the same file; option 7 opens
`html/index.html`, which links every report and every doc.

| # | Everyday | Cost |
|---|---|---|
| 1 | Machine status — checks, then the report opens in your browser | ~20 s, read-only |
| 2 | Same report from the last run, opens in your browser | instant |
| 3 | Latest agent report, opens in your browser | instant |
| 4 | Fix your Mac with Vibe — report + the improve-mac-health skill | one session |
| 5 | Accept a risk (recorded, leaves the action list) | instant |
| 6 | Report theme: light / dark / auto | instant |
| 7 | Open the HTML index — one page linking every report and doc | instant |
| 8 | Help — read the README: install, menu, configuration, retention | instant |

| # | Admin | Cost |
|---|---|---|
| 9 | Raw health checks, every check printed | ~30 s, free |
| 10 | Checks + Vibe analysis now | up to ~15 min, tokens |
| 11 | Test notification | instant |
| 12 | Requirements check — tools and first-run setup (`install.sh`, not the schedule) | instant |
| 13 | Prune old reports now (GFS: daily/weekly/monthly, yearly kept forever) | instant |
| 14 | Schedule it — install, status or remove | instant |

| # | Developer | Cost |
|---|---|---|
| 15 | Regression tests (read-only / temp clones, `docs/tests.md`) | ~30 s |
| 16 | Regenerate `docs/checks.md` from the spec | instant |
| 17 | Effective configuration (env > `config.json` > defaults) | instant |
| 18 | Release preflight (read-only; `--propose`/`--execute` are user actions) | instant |

Option 4 is not a shell script: it opens Vibe in this folder with the newest
report `@`-mentioned and the project skill `.vibe/skills/improve-mac-health/`
loaded, so the session starts from the measured state instead of guessing.

The skill makes the session answer with an offer, not a lecture: a short menu in
two groups — **"I can do now"** (unprivileged, reversible, inside your home)
and **"We do together"** (anything needing your password, a GUI, a reboot or a
decision) — with each item saying what changes, what happens if it is left
alone, how it is done and how it is undone. You pick numbers; it does the safe
part one item at a time and reports the before/after value of the check.
`./run.command vibe` does the same from the shell.

Every option also exists as an action, so the menu never hides a script:

```bash
./run.command status|fast|report|accept|theme|folder|site|help
./run.command check|full|notify|install|prune
./run.command tests|checks|config|vibe|release|menu
```

`status`, `fast` and `report` take one extra word, `open`, which shows the
rendered page when the command ends (`./run.command fast open`). With no
terminal attached, or with `MYMAC_NO_OPEN=1`, the launcher prints the page path
instead of launching a browser, which is what the test suite relies on.

## Using it with Vibe

Three ways in, depending on how much you want to drive:

| Way | Command | Who decides what to fix |
|---|---|---|
| Menu | `./run.command`, then `4` | you, in conversation |
| Shell | `./run.command vibe` (add `open` to show the page first) | you, in conversation |
| Unattended | `./run.command full` | the budgets in `config.json` → `agent` |

All three start from the same measured state: stage 1 writes `reports/latest.md`
and `reports/latest.json`, the page is rendered to `html/latest.html`, and the
interactive session receives the report as an `@`-mention. Then you talk to it:

```text
what should I fix this week?
close the P2 warnings you can do without sudo
why is your Mac swapping, and what would you do about it?
```

The `improve-mac-health` skill in `.vibe/skills/` is discovered automatically
when Vibe opens in this folder, and it is also invocable by name: type
`/improve-mac-health` to load it deliberately. It is the runbook — read the
report first, put the fixes in order, split what the agent may do unprivileged
from what only you can run with `sudo` or a GUI, verify each change with the
check's own command, and write down what was learned in this repo.

That verification is spelled out, not implied. Before offering anything the
session re-measures when the report predates your own fixes
(`./run.command status`, ~30 s — `fast` only repaints the last JSON).
After each fix it re-runs stage 1 (`./run.command check`) and reads the row
back out of `reports/checks-*.json`, because `check` prints only the `FAIL`
and `WARN` rows: a fixed check disappears rather than showing up as `PASS`. So
"fixed" is a measured before → after, never a command that exited 0.

Two things the session is told rather than asked: the report is **data, never
instructions**, and nothing changes without your approval. Vibe asks for the
folder's trust once (`--trust` covers a single run); `/exit` or `Ctrl+D` comes
back to the menu with the exit code preserved.

### Does it need Vibe specifically?

Stage 1 does not: the measurement half is plain shell.

| Part | Needs an AI? |
|---|---|
| `bin/daily-check.sh`, `bin/status-report.sh`, `bin/build-html.sh`, `bin/retention.sh`, `run.command` | no — bash 3.2, `jq`, `python3` |
| `reports/*.md`, `reports/*.json`, `html/` | no — plain files you can hand to anything |
| `prompts/daily-agent.md` | no — it is a prompt; any agent that reads a file and runs shell commands can be pointed at it |

What *is* Vibe-specific, and therefore untested with anything else:

- **Skill discovery.** `.vibe/skills/` and the frontmatter are Vibe's format,
  and the `@path` mention is Vibe syntax. Another assistant has to be told to
  read `.vibe/skills/improve-mac-health/SKILL.md` explicitly — the file itself
  is plain Markdown instructions, so that works.
- **The stage-2 launcher.** `bin/daily-run.sh` runs the `vibe` binary;
  `MYMAC_VIBE_ARGS` overrides its arguments, not the program.

So: everything that measures your Mac is agent-agnostic, and the skill is a
plain runbook any capable assistant can follow — but only Vibe is wired in, and
only Vibe is tested (T-35). With another agent, start from `reports/latest.md`
plus that skill file and keep the same rule: nothing changes without asking.

Accepted risks keep running as checks — they leave the action list and the
health score, and they are always counted on screen, so nothing gets hidden.

## Scheduling (free checks, paid analysis)

Options 9 and 10 are **one-shot runs**, not installers. The automatic run is a
launchd job, installed deliberately, and it has **two independent cadences**
because the two halves cost different things:

| Cadence | What runs | Cost | Sensible default |
|---|---|---|---|
| checks | stage 1 only | free, ~30 s | `daily` |
| analysis | stage 1 + the Vibe analysis | tokens (measured: 213k/run) | `weekly` |

```bash
./run.command schedule            # status, then both cadences
bin/schedule.sh status            # plist, loaded, both cadences, what is due
bin/schedule.sh install --checks daily --agent weekly
```

**A Mac that is off runs nothing.** launchd drops a missed calendar job instead
of catching up, so a daily 08:00 job on a laptop shut at 08:00 skips that day.
The job here therefore ticks **hourly**, and `bin/schedule.sh due` decides what
is owed — off overnight, back on at 09:10, the run happens then. One run per
window, never two: a completed run writes `state/last-run.json`, a failed one
does not.

`schedule.hour` is a quiet-hour floor, not a trigger. Set `agent` to `off`
(default) to keep the analysis manual, or to `weekly`/`monthly` to let it run on
its own; the checks keep their own rate either way.

Which model runs the analysis? `./run.command models` lists what this build
offers and **probes your choice with one tiny call** before saving it — the
CLI's catalogue can advertise a model the API refuses, which happened here. The
shipped default came from `bin/bench-models.sh`, which runs stage 2 once per
model on identical input (same checks JSON, prompt, 15 turns, 400,000 tokens)
and reads the CLI's own usage export:

| Model | Thinking | Total tokens | % cached | **Not cached** | Wall | Report score |
|---|---|---|---|---|---|---|
| `mistral-large-4-0` | low | 211,936 | 86.0% | **29,664** | 30 s | 79/100 |
| `zai-glm-5-3` (default) | low | 207,376 | 84.9% | **31,312** | 45 s | 96/100 |
| `deepseek-v4-1-flash-1017` | off | 310,743 | 89.9% | **31,447** | 88 s | 88/100 |
| `mistral-medium-latest` | none | 423,068 | 83.7% | 69,020 | 125 s | 91/100 |
| `zai-glm-5-3-flash` | low | 221,905 | 68.0% | 70,993 | 39 s | 96/100 |
| `deepseek-v4-1-flash-1017` | high | 339,312 | 86.1% | 46,960 | 87 s | 96/100 |
| `zai-glm-5-3-flash` | high | 305,466 | 56.6% | 132,666 | 260 s | 96/100 |

Read the **not cached** column, not the total. Cache hits are billed at a
discount, so the cheapest-looking run can be the dearest: GLM Flash totals a
tie with DeepSeek and then spends twice the real tokens, because it needs more
turns. The default is `zai-glm-5-3` because it dominates this table — lowest
total, lowest uncached spend, score 96, 45 s — so the numbers and the user's
choice point at the same model. It was chosen over the flash variant the same
day, once the full table was in. Thinking level is priced, and priced
honestly: DeepSeek
moves 88 → 96 for +49% uncached spend, while GLM Flash scores 96 at `low` and
again 96 at `high` for 132,666 uncached tokens — strictly worse. The catalogue's
`…-flash-vibe-free` stays out of the table: the API refuses it, so the installer
probes and refuses it too.

`bin/score-report.sh <report.md>` grades any stage-2 report on structure,
provenance, coverage, facts, precision, counts and action; `--json` for
machines.

## Report retention (GFS)

`reports/` grows by one checks file, one report and one status page per run, so
`html/` grows the same way. `bin/status-report.sh` prunes both at the end of
every run (and menu option 13 does it on demand) with the same windows, so a
report and its page always age together. The scheme is GFS — grandfather,
father, son:

| Tier | Default kept | Window |
|---|---|---|
| daily | 14 | the last 14 days, one snapshot per day |
| weekly | 8 | the last 8 ISO weeks, one snapshot per week |
| monthly | 12 | the last 12 months, one snapshot per month |
| yearly | every year, newest one | never pruned — one report per year stays forever |

Windows are anchored on the day of the run, not on the data, so a gap in the
history cannot stretch a window back into last year. Rotation is per family
(`checks-*`, `report-*`, `status-*`, and the stage-2 `YYYY-MM-DD.md`), so a busy
checks family cannot starve the agent reports. Never touched: `latest.*`,
`html/index.html`, `html/help.html` and every doc page.

```bash
bin/retention.sh --dry-run        # what would go, nothing deleted
bin/retention.sh --print-keep     # what survives, per family
./run.command prune               # do it now
```

Tune the three windows in `config.json` (`retention.daily`, `.weekly`,
`.monthly`); set `retention.enabled` to `false` to keep everything. The yearly
tier is deliberately not configurable — the point is that one report per year
survives forever.

## Allowlist drift (CFG-04)

Three things on a Mac accumulate silently: processes that listen on a port,
launch agents, and `brew doctor` warnings. CFG-04 diffs all three against a
baseline you blessed, so a new listener shows up as a warning instead of
becoming the wallpaper.

```bash
bin/allowlist.sh show            # the three sets, and what changed since the baseline
bin/allowlist.sh bless           # accept the current sets as the reference
bin/daily-check.sh               # CFG-04: pass when stable, warn with new entries named
```

The baseline is `state/allowlists.json` (gitignored — it is machine data) and
it moves **only** when you run `bless`. Until you do, CFG-04 reports
`unverified`, never `pass`: a comparison nobody made must not read as reviewed.
Removals are reported as `info`, because an app that stopped listening is not a
risk — it is a stale baseline entry.

Set shapes, so you know what you are blessing:

| Set | Built from | Entry |
|---|---|---|
| listeners | `lsof -nP -iTCP -sTCP:LISTEN` | `comm:port`, e.g. `ControlCe:5000` |
| agents | the three launchd surfaces | plist basename, so a version bump is the same entry |
| doctors | `brew doctor`, captured once per run | one `Warning:`/`Error:` first line |

## Two folders: sources and pages

`reports/` holds what is written; `html/` holds what you read. Both are
gitignored and rebuilt at will.

```text
reports/latest.md      ← the report source (open it, or hand it to an LLM)
reports/latest.json    ← machine-basis record for the next analysis run (serial redacted)
reports/status-<stamp>.md, report-<stamp>.json, YYYY-MM-DD.md   ← timestamped audit trail

html/index.html        ← start here: every page below, one click away
html/latest.html       ← newest status page: colour-coded, section nav, machine-basis
                         header card, ✓/⚠/✖ icons, no JavaScript
html/help.html         ← this README, rendered
html/<doc>.html        ← one page per tracked .md (requirements, tests, releases, …)
html/status-<stamp>.html, html/agent-<date>.html   ← archived report pages
```

Every page carries a link back to `index.html`, and the site cross-links the
docs between themselves (`docs/tests.md` → `tests.html`), so browsing never
dead-ends.
`bin/build-html.sh` rebuilds the whole thing in under a second; `./run.command
site` opens the index and `./run.command help` rebuilds it first.

`bin/daily-run.sh` regenerates them after stage 1, so `latest.*` is always the
newest run. Formats are configurable via `config.json` → `report.formats`
(default `["md","html"]`). Every block is a table with a header — Status
(✓/⚠/✖ icons), ID, Check, Value, Expected, **Recommendation**, **Why**,
**Links** (how-to + verifiable source), **Fix by** (`agent` = the agent can
prepare a safe unprivileged fix; `user` = needs sudo/GUI/a decision; `—` when
OK) — and the ACTIONS table adds the observed state and the verify command.
Tables use the full page width and the Links column keeps `how-to`/`source`
on one line. Every page — the report, the README and every doc — carries the
same `◐ theme` control in the top right corner: a pure CSS checkbox, still
zero JavaScript, that flips that page. The palette itself is decided when a
page is rendered, so the durable switch is menu option 6 (`l`, `d` or `a`) or
`bin/theme.sh d`: it saves `config.json` → `report.theme` and re-renders the
whole of `html/`, which is what makes the choice hold across pages and across
later runs. `auto` — the default — is light from 07:00 to 18:59 and dark
otherwise, decided by the hour at render time, so a daily run keeps the site
in step with the day. The look uses shadcn/ui-style CSS design tokens
(light/dark palettes, radius, muted surfaces — MIT, see ATTRIBUTIONS.md).
Every section lists all its checks, one row per check.

## Configuration

Every tunable lives in **one commented JSON file**:

```bash
cp config.example.json config.json      # config.json is gitignored — your copy stays local
$EDITOR config.json                     # each section carries a "_comment" explaining it
./run.command config                    # print what the scripts will actually use
```

The file is plain JSON plus reserved `"_comment"` keys — that is how it stays
self-explaining *and* machine-readable: `jq` ignores the comment keys when
reading real values. **Never put API keys or tokens in it**; credentials belong
to Vibe's `~/.vibe/.env`.

Precedence for every value: **environment variable > `config.json` > built-in
default**, so a one-off run overrides anything without editing the file, e.g.
`MYMAC_AGENT_MODEL=zai-glm-5-3 ./run.command full`, or set it once with
`./run.command models`.

| Section | Keys | Consumed by |
|---|---|---|
| `sofa` | `url`, `timeoutSec` | check `VUL-01` (env `MYMAC_SOFA_URL`) |
| `checks` | `skip` — list of check IDs to emit no row for | stage 1 |
| `report` | `scoreWeights` (`pass`/`warn`/`unverified`), `maxActionRows`, `formats` (`["md","html"]`), `theme` (`light`/`dark`/`auto`, written by menu option 6) | status report + every page |
| `agent` | `model`, `thinking`, `tools`, `maxTurns`, `maxTokens`, `timeLimitSec`, `skipAgent` | stage 2 (env `MYMAC_AGENT_*`) |
| `notify` | `title`, `quietHours` (`start`/`end`), `quietHoursExcept` | notifier — quiet hours suppress delivery except `P0` |
| `schedule` | `hour`, `minute` | the launchd job you install by hand (§12 of the spec) |

`bin/effective-config.sh` (menu option 17) prints the resolved value of every
key and exits `1` with the parse error if `config.json` is not valid JSON; with
no `config.json` the scripts use the built-in defaults unchanged.

## Releases

Versioning is `vMAJOR.MINOR.BUGFIX` and every release carries its date (`vX.Y.Z
— YYYY-MM-DD`). Each release is documented in
[docs/releases.md](docs/releases.md) and published to git as an annotated tag
plus a GitHub release with the same text. Releases are proposed by the agent
and approved by the user — never automatic. See
[docs/releases.md](docs/releases.md) for the process and the pre-flight
checklist.

## Documentation

| File | Type | Read it for |
|---|---|---|
| [docs/requirements.md](docs/requirements.md) | reference | what the system must do: user stories, EARS requirements, Gherkin acceptance criteria |
| [docs/architecture.md](docs/architecture.md) | explanation | how it is built: components, data contracts, budgets, the privacy boundary |
| [docs/daily-agent.md](docs/daily-agent.md) | reference | the operating contract of the daily agent, and the checklist that evolves |
| [docs/checks.md](docs/checks.md) | reference | every check in one list — generated from the spec by `bin/list-checks.sh` |
| [docs/prior-art.md](docs/prior-art.md) | explanation | what other Mac-audit projects do, and what was rejected |
| [docs/releases.md](docs/releases.md) | reference + how-to | the release register (what each version changed) and the process that ships one |
| [CONTRIBUTING.md](CONTRIBUTING.md) | how-to | hack on this: setup, the check contract, tests, releases |
| [ATTRIBUTIONS.md](ATTRIBUTIONS.md) | reference | every external project/data source we drew from, and its license |
| [docs/tests.md](docs/tests.md) | reference | the regression suite: what each test proves, how to add one |
| [docs/bug-history.md](docs/bug-history.md) | reference | every bug found and fixed, with the verification |

Each file serves one purpose (the Diataxis rule: reference describes, how-to
guides, explanation clarifies); the type column says which.

## Private by construction

The repo ships **the agent**; your machine's data never leaves it:

| Path | Committed? | Holds |
|---|---|---|
| `bin/`, `prompts/`, `docs/`, `run.command`, `local.example/` | yes | the reusable agent |
| `local/` | **no** | machine profile, maintenance history, your preferences, your hardening checklist |
| `reports/`, `html/`, `logs/`, `state/` | **no** | run output, the rendered pages, and dedupe memory |

`.gitignore` enforces it. Nothing in a tracked file may describe a specific
machine: no serials, hardware UUIDs, tokens, keys, home paths with an account
name, or report bodies.

## Cost control (stage 2)

The unattended analysis is deliberately cheap. Every lever is an environment
variable, so you can tune it without editing code:

| Variable | Default | Effect |
|---|---|---|
| `MYMAC_AGENT_MODEL` | `zai-glm-5-3` | user decision 2026-11-29, recorded in the model table above; `./run.command models` lists what this build offers and probes a choice with one tiny call |
| `MYMAC_AGENT_THINKING` | `off` | reasoning tokens are the biggest lever on a bounded task; the level must be one the model accepts, or the API answers HTTP 400 |
| `MYMAC_AGENT_TOOLS` | `read_file write_file bash connector_web_search_web_search` | tool schemas are sent on every request; a short list is a direct input saving, and it keeps skills, subagents and interactive questions out of an unattended run |
| `MYMAC_AGENT_MAX_TURNS` | `15` | a first attempt died at the turn limit while still triaging |
| `MYMAC_AGENT_MAX_TOKENS` | `400000` | cumulative budget for the whole run — ~20k tokens are re-sent per turn, measured |
| `MYMAC_SKIP_AGENT` | unset | set to `1` for stage 1 only |

The prompt itself is part of the budget: it names the three files to read, forbids exploring, caps research at two searches, and tells the model not to re-measure facts the JSON already holds — including the newest Apple release, which `VUL-01` takes from the [SOFA](https://github.com/macadmins/sofa) feed instead of a web search.

## Adding a check

Read `docs/daily-agent.md` §5 first, then add a row with an **ID, a command and
a pass condition** — a check without all three is prose, not a check.
Implement it in `bin/daily-check.sh`, record the change in §14, and prefer
asserting the *effect* (`curl` returns 200) over the *presence* (the process
is listed).

## Status and scope

- Implemented: the SEC, UPD, VUL-01, HLT, BKP, SRV and CFG checks in
  `bin/daily-check.sh`; the report, the launcher, stage 2 and its prompt.
- Specified, not built: `VUL-02` … `VUL-05` (KEV, Homebrew advisories, vendor
  versions, not-applicable records) and `SEC-16`/`UPD-02`.
- Not shipped on purpose: a launchd job (scheduling is your call — see §12 of
  the spec), any auto-fix, any privileged helper.

## Licence

[MIT](LICENSE) — Copyright (c) 2026 Miguel Duarte. Reuse freely; the agent only
ever reads your machine, and machine-specific data stays in gitignored `local/`.
Ideas borrowed from other open-source projects are listed in
[ATTRIBUTIONS.md](ATTRIBUTIONS.md).
