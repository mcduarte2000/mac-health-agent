# Contributing to macOS Health Agent

Modelled on [gfreedman/mac_audit's CONTRIBUTING.md](https://github.com/gfreedman/mac_audit/blob/main/CONTRIBUTING.md), adapted to a no-build, bash-only project. Thanks for improving this — the goal is a Mac audit anyone can run, read and trust.

## Dev setup

```bash
git clone https://github.com/mcduarte2000/mac-health-agent.git
cd mac-health-agent
./install.sh                     # checks requirements, creates local/ + config.json, runs tests
$EDITOR local/machine.md         # fill in your machine (never commit it)
```

Requirements: **macOS**, `/bin/bash` 3.2 (system), `jq`, `python3`, `git`.
Optional: `gh` (releases), `vibe` (stage 2), Homebrew (update checks).
`./install.sh --check` is read-only; `--install-missing` lets it `brew install`
missing tools (it never pipes curl into bash). There is no build.

Run it:

```bash
./run.command              # the menu (double-clickable)
./run.command status       # one read-only status run, ~20 s
bin/run-tests.sh           # the regression suite, ~30 s, safe anytime
```

## Project structure

```bash
run.command          double-clickable launcher menu + shell interface (bash 3.2 only)
bin/
  daily-check.sh     STAGE 1 — 63 deterministic read-only checks → reports/checks-*.json
  daily-run.sh       stage 1 + stage 2 (Vibe agent), the scheduled entry point
  status-report.sh   stage-1 JSON → reports/status-<stamp>.md/.html + latest.* aliases
  report-html.sh     status .md → single-file .html (no JavaScript)
  render-md.sh       .md → single-file .html (theme, link map, back-link to the index)
  build-html.sh      builds html/: index.html + one page per tracked .md + report pages
  help.sh            builds html/ and opens it (menu option 7)
  retention.sh       GFS rotation of reports/ and html/: daily/weekly/monthly + every year
  theme.sh           re-renders latest.html with a forced theme (light|dark|auto)
  list-checks.sh     regenerates docs/checks.md from the spec + cross-checks IDs
  allowlist.sh       the three allowlists (listeners/agents/doctors) + bless/show/diff (CFG-04)
  schedule.sh        launchd job: install/remove/status/due (hourly tick)
  scheduled-run.sh   the job entry point: runs daily-run.sh only when due
  models.sh          the build's model catalogue + a probe (stage-2 model choice)
  score-report.sh    grades a stage-2 report against its checks JSON
  run-tests.sh       regression suite, documented in docs/tests.md
  release.sh         phased release: --preflight / --propose / --execute (user-gated)
  notify.sh          one macOS notification
  lib-config.sh      config loader: env var > config.json > default
  effective-config.sh  print the resolved configuration
prompts/daily-agent.md  the stage-2 prompt (the agent's contract)
.vibe/skills/improve-mac-health/SKILL.md  the skill menu option 4 hands to Vibe
docs/
  daily-agent.md     the spec: architecture, §5 check tables, thresholds, changelog §14
  checks.md          GENERATED from the spec by bin/list-checks.sh — never edit by hand
  requirements.md    user stories + EARS + Gherkin
  architecture.md    components, data contracts, budgets, privacy boundary
  tests.md           the regression suite contract
  bug-history.md     every corrected bug, with its verification
  releases.md        release policy, register, process
  prior-art.md       what was borrowed from other projects and what was rejected
local.example/       templates for local/ (machine data — gitignored in real use)
config.example.json  commented config template ("_comment" keys keep it valid JSON)
LICENSE              MIT
```

## How a check works — the contract

A check is **one row in `docs/daily-agent.md` §5** (stable `ID`, severity if
failing, `Check`, `Command`, `Pass condition`) plus **one `emit` call in
`bin/daily-check.sh`**. That is the whole contract; `bin/list-checks.sh` fails
the test suite if the two drift.

Rules for every check:

- **Read-only, unprivileged, no sudo.** If a fact needs root, the check reports
  `unverified` and the row's command says what you can run by hand.
- **Never read secrets.** File *modes* (`stat -f %Lp`) are fine; contents are
  not. Never print key material, tokens, serials or UUIDs.
- **Never guess.** If a command cannot run or its output cannot be parsed, emit
  `unverified` — silence/unknown beats a wrong fact.
- **bash 3.2**: no `case` inside `$( )`, no associative arrays, `local x` on its
  own line before the command (a command after `local x=` resets `$?`).
- **English everywhere** the user reads.
- Verify the command live on a real Mac before wiring it in, and record what it
  actually printed in `docs/bug-history.md` if it surprised you.

Adding a check, end to end:

```bash

### 1. add the row to docs/daily-agent.md §5 (ID, severity, command, pass condition)

### 2. add the emit logic to bin/daily-check.sh

### 3. regenerate + cross-check

bin/list-checks.sh            # rewrites docs/checks.md; must print "no drift"

### 4. record the change in the spec §14 changelog

### 5. run the suite

bin/run-tests.sh
```

Retiring a check: never reuse its ID. Mark the row retired in the spec and keep
the ID out of `daily-check.sh`.

A check can be **data-driven** instead of hard-coding its facts: SEC-14
classifies resolvers from `dns-providers.yaml` (read by
`bin/dns-classify.py`, documented in `docs/dns-providers.md`). Contributors
edit the YAML — an entry needs plain port-53 addresses, a statement of what
the variant blocks and a source — and T-53 fails if the YAML and the document
drift apart. The parser is strict on purpose: a malformed table fails loudly
and the check reads `unverified`, never a guess.

## Testing

`bin/run-tests.sh` (contract in `docs/tests.md`). Two rules:

- Tests are **read-only on the real machine**, or they run in a `mktemp` clone
  of the tree. Never write to the real `state/`, `config.json` or tracked files
  from a test.
- Add a row to the `docs/tests.md` table and a `T-nn` block in
  `bin/run-tests.sh` in the same commit. If your change can regress, it needs a
  test.

Run `./run.command tests` or `bin/run-tests.sh --quick` while iterating.

## Cutting a release

Releases are user-approved, never automatic (docs/releases.md). Versioning is
`vMAJOR.MINOR.BUGFIX — YYYY-MM-DD`.

```bash
bin/release.sh --preflight          # read-only checks, fast tests
bin/release.sh --propose v1.2.0     # full proposal text; nothing is changed

# …you review the text, edit docs/releases.md if needed…

bin/release.sh --execute v1.2.0     # THE APPROVAL: commit, push dev, cut main on the
                                    # first release, tag, push tag, gh release create
bin/release.sh --execute v1.2.0 --dry-run   # print every command, change nothing
```

The script is idempotent: existing tags/releases are detected and skipped.
Preflight runs the regression suite, the secret scan and the gitignore check
before anything is pushed.

## Style guide

- Files `lowercase-kebab.md`, headings sentence case; English everywhere.
- Shell: bash 3.2 only (see the gotchas above); `set -u`; exit codes `0/1/2/3`
  mean green/warn/fail/could-not-run, `64` means usage error — keep the
  contract.
- JSON config stays valid JSON: explanations live in reserved `"_comment"` keys.
- Logs and histories (`docs/bug-history.md`, the spec §14,
  `local/maintenance-log.md`) are **append-only**.
- No secrets, serials, UUIDs or `local/` paths in anything tracked.
  `bin/run-tests.sh` T-08 enforces it.
- Match the existing voice in docs: direct, numbers with units, no filler.

## Pull requests

1. Branch from `dev` (`git checkout -b feat-thing dev`), keep commits small.
2. `bin/run-tests.sh` green; `bin/list-checks.sh` reports no drift.
3. No machine data in the diff (`git diff` review + T-08).
4. Update the docs that your change makes stale — in the same PR — and append
   to `docs/bug-history.md` if you fixed a bug.
