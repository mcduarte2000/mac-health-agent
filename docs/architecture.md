# Architecture

**Status:** as implemented and verified on 2026-11-29. Requirements live in
`docs/requirements.md`; the agent's operating contract lives in
`docs/daily-agent.md`.

## 1. Why this shape

Four constraints drove every decision:

1. **Facts must not depend on a model's mood.** A deterministic script measures;
   an LLM interprets. They never do the same job.
1. **Silence means healthy.** The system speaks only when something needs the
   user.
1. **The repo is public, the machine is not.** Everything shareable is
   committed; everything that describes one Mac is gitignored.
1. **Unattended runs must be cheap.** A daily analysis has a hard budget in
   turns, tokens, time and tools.

## 2. System context

```bash
                 ┌────────────────────────────────────────────────────┐
   user  ──────► │  run.command  (double-click menu / shell actions)   │
                 └──────┬───────────────────────────────┬─────────────┘
                        │                               │
                        ▼                               ▼
              bin/daily-check.sh              bin/daily-run.sh ──► vibe (stage 2)
              stage 1, read-only                     │                │
                        │                            │                ▼
                        ▼                            │      reports/YYYY-MM-DD.md
              reports/checks-<stamp>.json           │      state/daily-agent.json
                        │                            ▼
                        ▼                    bin/notify.sh ──► macOS notification
              bin/status-report.sh
                        │
                        ▼
              reports/status-<stamp>.md + html/status-<stamp>.html, reports/latest.md
              + html/latest.html, and html/ (index.html + one page per doc)

   network: softwareupdate (Apple), sofafeed.macadmins.io (SOFA), 127.0.0.1 (services)
   scheduled by: optional launchd job (bin/schedule.sh, menu option 14 — installed per machine)
```

## 3. Components

| Component | File | Responsibility | Depends on |
|---|---|---|---|
| Launcher | `run.command` | Menu + shell dispatch over the scripts; exit-code pass-through | `/bin/bash` only |
| Config loader | `bin/lib-config.sh` | Reads `config.json` (gitignored) with env > file > default precedence | `jq` |
| Config viewer | `bin/effective-config.sh` | Prints resolved values; validates the JSON | `jq` |
| Stage 1 | `bin/daily-check.sh` | 63 read-only checks → JSON + log, exit 0/1/2/3 | bash 3.2, `jq`, `curl`, system tools |
| Report | `bin/status-report.sh` | JSON → human page: blocks, score, delta, actions → `status-<stamp>.md` + `.html` + `latest.*` | stage 1 output, the spec, `local/` checklist |
| HTML renderer | `bin/report-html.sh` | status .md → single-file .html, zero JavaScript, full-width tables, dashboard, light/dark/auto theme (REPORT_THEME) | python3 |
| Models | `bin/models.sh`, `bin/bench-models.sh` | What the CLI offers (from its catalogue), a one-call probe, and an identical-input run per model → the cost/quality table in `docs/daily-agent.md` §12 | `vibe`, python3 |
| Scheduling | `bin/schedule.sh`, `bin/scheduled-run.sh` | launchd job `local.mymac.health` ticks hourly; `schedule.sh due` decides from `config.json` + `state/last-run.json` whether the period (daily / weekly / monthly) is covered, so a Mac that was off catches up within the hour | bash 3.2, `jq`, `launchctl` |
| Allowlists | `bin/allowlist.sh` | Builds the listener / launch-agent / brew-doctor sets, diffs them against the blessed baseline in `state/allowlists.json`, and blesses a new one; CFG-04 is the check, this is the tool | bash 3.2, `jq`, `lsof`, `brew` |
| Theme switch | `bin/theme.sh` | `l`/`d`/`a` → writes `config.json` → `report.theme` and re-renders every page in `html/`; `--no-save` for a one-off | bash 3.2, `jq` |
| Retention | `bin/retention.sh` | GFS rotation of `reports/`: daily/weekly/monthly windows, every year kept forever; per family, wall-clock anchored | python3 |
| Site builder | `bin/build-html.sh` | Builds `html/`: `index.html`, one page per tracked doc, the stage-2 report pages; skips `local/` and `local.example/` | `bin/render-md.sh`, `git ls-files` |
| Help | `bin/help.sh` | Builds `html/` and opens it (menu option 7); renders a single file on request | `bin/build-html.sh` |
| Markdown renderer | `bin/render-md.sh` | .md → single-file .html: headings + nav, lists, code, tables, link map to the other pages, back-link to the index, palette (auto = hour of the render) with the top-right CSS-only toggle, no JavaScript | python3 |
| Tests | `bin/run-tests.sh` | regression suite (see `docs/tests.md`), read-only or temp-clone only | bash 3.2, `jq`, `git`, python3 |
| Release | `bin/release.sh` | phased, user-gated release: --preflight / --propose / --execute | bash 3.2, `git`, `gh` |
| Installer | `install.sh` | requirements check + local setup + quick tests; `--check` read-only | bash 3.2 |
| Contributing | `CONTRIBUTING.md` | dev setup, the check contract, tests, releases, PR rules | — |
| Attributions | `ATTRIBUTIONS.md` | external projects/data sources, what was taken, licenses | — |
| Runner | `bin/daily-run.sh` | Stage 1 → stage 2, one log, budget enforcement | `vibe`, API key, network |
| Analyst prompt | `prompts/daily-agent.md` | Stage 2 instructions: triage, diff, ≤2 searches, notify-or-silent | the JSON, state, previous report |
| Notifier | `bin/notify.sh` | One macOS notification | `osascript` |
| Vibe skill | `.vibe/skills/improve-mac-health/SKILL.md` | The runbook menu option 4 loads: triage order, agent-vs-user split, verification, which repo files to update | Vibe skill loader |
| Spec | `docs/daily-agent.md` | Contract: checks, thresholds, severity, evolution, scheduling | — |
| Requirements | `docs/requirements.md` | User stories, EARS, Gherkin | — |
| Prior art | `docs/prior-art.md` | What was borrowed, what was rejected and why | — |
| Check list | `docs/checks.md` | Generated from the spec §5 by `bin/list-checks.sh`; cross-checked against stage 1 | python3 |
| Tests doc | `docs/tests.md` | what each regression test proves, how to add one | — |
| Bug history | `docs/bug-history.md` | every corrected bug: symptom, root cause, fix, verification | — |
| Licence | `LICENSE` | MIT, Copyright (c) 2026 Miguel Duarte | — |
| Private record | `local/` (gitignored) | machine profile, maintenance log, preferences, hardening checklist | — |

## 4. Runtime flow

```bash
stage 1                     stage 2 (optional)
─────────                   ─────────────────
bin/daily-check.sh          bin/daily-run.sh
  ├─ SEC (16)                 └─ vibe -p prompts/daily-agent.md
  ├─ UPD (5)                     ├─ reads: newest JSON, state, previous report
  ├─ VUL (1, SOFA)               ├─ ≤ 4 bash calls, ≤ 2 searches
  ├─ HLT (8)                     ├─ writes: reports/YYYY-MM-DD.md, state, log entry
  ├─ BKP (3)                     └─ notifies only if P0/P1 due
  ├─ SRV (5)
  └─ CFG (4)
        │
        ▼
  emit <id> <status> <value> <expected> <detail>   (TSV, truncated, tab-safe)
        ▼
  jq builds reports/checks-<stamp>.json  {schema, generatedAt, host, counts, checks[]}
        │
        ├─► logs/daily-check.log   (one header line + non-green rows)
        ├─► bin/status-report.sh  (human page: .md + .html + latest.* aliases)
        └─► stage 2 / reports
```

## 5. Data contracts

**`reports/checks-<stamp>.json`** — the one contract between the stages:

```json
{
  "schema": 1,
  "generatedAt": "2026-11-28T20:46:00Z",
  "localDate": "2026-11-28",
  "host": "my-mac",
  "durationSec": 19,
  "counts": {"pass": 22, "warn": 4, "fail": 2, "unverified": 2, "info": 12},
  "checks": [{"id": "SEC-01", "status": "pass", "value": "on", "expected": "on", "detail": "…"}]
}
```

- `status` is one of `pass | warn | fail | unverified | info`. `unverified` is a
  first-class value: a check that could not run is never reported as green.
- `id` is stable and never reused; stage 2 dedupes notifications by
  `{id}:{status}:{fact}`.

**Exit codes, everywhere:** `0` all green · `1` warnings · `2` failures · `3`
the checks could not run · `64` usage error (launcher, notifier).

**Other artifacts:** `reports/status-<stamp>.md` + `status-<stamp>.html` and the
stable aliases `reports/latest.md` / `reports/latest.html` (human page,
refreshed by every `daily-run.sh`), `reports/report-<stamp>.json` +
`reports/latest.json` (machine-basis record the next AI run reads — schema keys:
`report_id` · `generated_at` · `schema_version` · `collector_version` ·
`machine` · `os` · `posture` · `patch` · `result` · `pii(redacted)` · `checks`),
where `machine` carries `model_identifier` (MacBookPro17,1), `board` (platform
code from `board_code()` in `bin/lib-config.sh`, shared with `VUL-01`) and
`device_url` (the AppleDB page built from the model identifier),
`reports/YYYY-MM-DD.md` (stage 2 report), `logs/*.log`, `state/daily-agent.json`
(dedupe memory, disposable), `state/accepted-risks.txt` (`ID  # reason —
accepted <date>`).

## 6. Stage 1 internals

- One `emit` helper writes TSV rows; tabs/newlines are stripped and fields are
  length-capped, so a single check can never corrupt the record. `jq -R -s`
  turns the TSV into the JSON.
- Checks are grouped by ID prefix: `SEC-` security, `UPD-` currency, `VUL-`
  vulnerabilities, `HLT-` hardware/capacity, `BKP-` backup, `SRV-` services,
  `CFG-` config drift.
- **Adding a check** = one row in `docs/daily-agent.md` §5 (ID, severity,
  command, pass condition) + one `emit` call + one §14 changelog row. Nothing
  else.
- **bash 3.2 constraints** (learned the hard way, in the log): no associative
  arrays, no `case` inside `$( … )`, and `local rc` declared *after* a command
  resets `$?` — declare it before.
- Checks assert **effects where possible** (`curl` returns 200), not just
  presence.

## 6a. Configuration

`config.example.json` is the commented template; the user copies it to
`config.json` (gitignored, like all per-machine data). Documentation lives in
reserved `"_comment"` keys, which is what keeps the file valid JSON *and*
self-explaining. Every script sources `bin/lib-config.sh` and resolves each
value as **environment variable > `config.json` > built-in default**, so
`MYMAC_AGENT_MODEL=… ./run.command full` overrides a single run without touching
the file. `bin/effective-config.sh` (menu option 17) prints the resolved values
and exits 1 on invalid JSON. Sections: `sofa`, `checks`, `report`, `agent`,
`notify`, `schedule`.

## 7. Stage 2: the bounded analyst

`bin/daily-run.sh` invokes, verbatim:

```text
vibe --prompt-file prompts/daily-agent.md --workdir <repo> --trust
     --output text --approval-policy auto-approve
     --thinking off --model mistral-medium-3.5
     --max-turns 15 --max-tokens 400000 --time-limit 900
     --enabled-tools read_file --enabled-tools write_file
     --enabled-tools bash --enabled-tools web_search
```

Why each knob exists:

| Knob | Default | Why |
|---|---|---|
| `--approval-policy auto-approve` | required | nobody is there to answer a prompt; mitigated by the prompt's no-sudo rule and write confinement |
| `--model` | `mistral-medium-3.5` | the daily analysis must not inherit the interactive model (`MYMAC_AGENT_MODEL` overrides) |
| `--thinking` | `off` | reasoning tokens dominate a cheap run, and this model accepts only off or high (`low` → HTTP 400) |
| `--enabled-tools` | 4 tools | tool schemas are resent per request — a direct input-token saving — and it keeps skills, subagents, cron and `ask_user_question` out of an unattended run |
| `--max-turns` / `--max-tokens` / `--time-limit` | 12 / 60 000 / 900 s | hard budgets; exhaustion exits non-zero and the runner sends one P1 |

The prompt is part of the budget: it names the three input files, forbids
exploration, forbids re-measuring facts the JSON already holds, caps research at
two searches (VUL-01 is a fact, so Apple's pages and the KEV catalogue are out
of scope for macOS), and requires silence on green days. Writes are confined to
`reports/`, `state/`, `logs/` and one `local/maintenance-log.md` entry.

## 8. Launcher

`run.command` is a bash 3.2 script: `cd` to its own directory, then either the
menu (no argument + TTY) or one action
(`status|fast|check|full|vibe|accept|notify|report|folder`). It refuses the menu
without a TTY (exit 64), checks that each target script exists and is executable
(exit 3 with the `chmod` hint), and returns the child's exit code unchanged. The
`vibe` action generates a fresh status report and opens an interactive session
in the repo with that report as the opening context (`vibe --workdir <repo>
--trust "… @reports/status-….md …"`).

## 9. Privacy boundary

```bash
 committed (public)                          gitignored (the local machine only)
 ─────────────────                           ────────────────────────
 AGENTS.md, README.md                        local/
 bin/, prompts/, run.command                    ├─ machine.md          profile + open issues
 docs/ (spec, requirements,                     ├─ maintenance-log.md  history
       architecture, prior-art)                 ├─ user-preferences-and-decisions.md
 local.example/ (templates)                    ├─ hardening-and-maintenance.md
 .gitignore                                   └─ archive/
                                             reports/, logs/, state/   run output + memory
```

Rule enforced by review, not by tooling: *does this line describe the agent or
the machine?* Machine answers go to `local/`. Never committed: serials, hardware
UUIDs, tokens, keys, `.env`, Keychain contents, account home paths, report
bodies.

## 10. Operations

- **Manually:** `./run.command` (menu) or `./run.command status|check|full`.
- **Scheduled:** one hourly launchd job (`local.mymac.health`) whose tick asks
  `bin/schedule.sh due` what is owed — the free checks and the paid analysis run
  on independent cadences. The full design, with the generated plist, is
  `docs/daily-agent.md` §12. Whether it is installed on the machine is the
  user's call; `./run.command` option 14 installs, reports or removes it.
- **Verified by:** `bash -n` on every script, live runs of each action,
  stub-`vibe` argv checks, and a first-run test on a throwaway copy with no
  `local/` and no `reports/`.

## 11. File map

```text
AGENTS.md                 agent contract (tiers, cookbook, workflow)
README.md                 what it is, quick start, configuration, cost controls
config.example.json       commented configuration template (copy to config.json)
run.command               launcher
docs/requirements.md      user stories + EARS + Gherkin (this file's sibling)
docs/daily-agent.md       operating spec, checklist, thresholds, evolution
docs/architecture.md      this file
docs/prior-art.md         borrow/reject log
bin/daily-check.sh        stage 1
bin/status-report.sh      report
bin/daily-run.sh           stage 1 + stage 2
bin/schedule.sh            the launchd job: hourly tick + what is due
bin/models.sh             what the CLI offers + a one-call probe
bin/bench-models.sh        stage 2 once per model, identical input (the §12 table)
bin/notify.sh             notification
prompts/daily-agent.md    stage 2 prompt
local.example/            templates for local/
local/                    machine data (gitignored)
reports/ logs/ state/     run output (gitignored)
```

## 12. Non-goals and known limitations

- No auto-fix, ever: the agent proposes, the user decides and runs (Tier 2/Tier
  3).
- No passwordless `sudoers`, no `curl | bash`, no interactive prompts in
  unattended runs.
- `VUL-02`…`VUL-05`, `UPD-02` and the `SEC-16` baseline diff are specified but
  not built.
- The health score is a glance, never a gate; exit codes are the gate.
- SOFA is a third-party mirror of Apple's releases: if it lags, `VUL-01` lags;
  the row carries the release date and the feed URL so the claim stays
  auditable.
- One machine per clone: this repo audits the Mac it runs on; every other
  machine gets its own clone (and its own gitignored `local/`).
