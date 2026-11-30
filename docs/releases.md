# Releases

Two things live here: the **release process** (how a version gets out) and the
**release register** (what each version changed), newest last. Every release is
documented in the register **and** published to git as an annotated tag plus a
GitHub release whose notes are the same text. The agent never releases on its
own: it proposes, the user approves, then the agent executes.

## Versioning rule — `vMAJOR.MINOR.BUGFIX`

| Bump | When |
|---|---|
| **MAJOR** | The contract breaks: exit codes change, the JSON schema changes, a script's CLI changes, a config key is removed or renamed, a check ID is retired. |
| **MINOR** | Backward-compatible addition: a new check or check group, a menu option, a config section, a document, a new script. |
| **BUGFIX** | Fixes only: a check that measured the wrong thing, a crash, a wrong count. |

**The date is always part of the release.** Tag and title are `vX.Y.Z —
YYYY-MM-DD`, and the entry in this file carries the same date. Example: `v1.2.3
— 2026-11-28`.

## Process — driven by `bin/release.sh`

The process is scripted (modelled on gfreedman/mac_audit's `release.sh`, see
`docs/prior-art.md` §7) but **user-gated**: the agent only ever runs the
read-only modes; `--execute` is the user's approval action.

1. **Proposal.** `bin/release.sh --propose vX.Y.Z` runs the full preflight
   (branch, tools, clean tree, `bash -n`, gitignore coverage, secret scan, valid
   `config.example.json`, green regression suite, tag absent locally and on
   origin, release entry present in this file) and prints the version, date,
   release text and the exact commands. Nothing is changed. The agent runs this
   mode and shows the proposal in chat.
1. **Text.** The release text is the `## <version> — <date>` section of this
   file (for example `## v1.2.0 — 2026-11-29`) — human-written, never
   auto-generated; the script refuses to execute without it. `--propose` drafts
   the section if it is missing. The shape of that section is the template
   below.
1. **Approval + execution (user).** `bin/release.sh --execute vX.Y.Z` —
   running it IS the approval. It re-runs preflight, commits this file, pushes
   `dev`, pushes `main` to the same commit (created at the first release,
   fast-forwarded afterwards), creates the annotated tag `vX.Y.Z` (message
   `vX.Y.Z — YYYY-MM-DD` plus the release text), pushes the tag, creates the
   GitHub release with the same text, and verifies. `--dry-run` prints every
   command without pushing, tagging or releasing. Idempotent: an existing
   tag/release is detected and skipped.

Manual equivalent of one execution (for the record):

```bash
git push origin dev && git push origin dev:main   # main follows the release commit
git tag -a vX.Y.Z -m "vX.Y.Z — YYYY-MM-DD" -m "<release text>"
git push origin vX.Y.Z
gh release create vX.Y.Z --title "vX.Y.Z — YYYY-MM-DD" --notes-file <release-notes.md>
git ls-remote --tags origin vX.Y.Z && gh release view vX.Y.Z   # verify
```

### One-time prerequisites — status 2026-11-28

Done: the GitHub repo exists and is public (`gh api repos/mcduarte2000/mac-health-agent`), the local repo is initialised, `origin` is `https://github.com/mcduarte2000/mac-health-agent.git`, and the **first push went to `dev`** (commit `d8666e1`, 21 files, verified with `git ls-remote` and the GitHub branches API).

Remaining, user-gated: every further push, every tag, every `gh release
create`. The agent asks before each one.

## Branch strategy

- **`dev` is the working branch.** All work lands there; the first push
  (`d8666e1`, 2026-11-28) created it on `origin`.
- `main` is created from `dev` when the first release is cut, so the released
  state is always a tagged commit.
- Tags and GitHub releases are created **from `dev`, after user approval of the
  release text** — the tag message and the release notes are identical.
- Pre-flight before every push or tag (run, don't assume): `git status
  --porcelain` shows only intended files, and `git check-ignore local reports
  logs state config.json` lists all five.

## Release text template

```markdown

## The release text, filled in — `vX.Y.Z — YYYY-MM-DD`

One-line summary.

### Added in vX.Y.Z

- …

### Changed in vX.Y.Z

- …

### Fixed in vX.Y.Z

- …
```

## v1.0.0 — 2026-11-28

First public release: a deterministic, read-only health agent for one Mac,
with a bounded AI pass on top. 63 checks run unprivileged in ~20 s and exit
0/1/2/3; a human report (Markdown + single-file, JavaScript-free HTML) and a
machine-basis JSON are written per run; 28 regression tests guard it all.

### Added in v1.0.0

- Stage 1 (`bin/daily-check.sh`): 63 read-only checks across security (SEC),
  updates (UPD), vulnerabilities via the SOFA feed (VUL), hardware/performance
  (HLT), backup (BKP), services/config (SRV/CFG), emitting JSON + a TSV log.
- Stage 2 (`bin/daily-run.sh` + `prompts/daily-agent.md`): bounded Vibe pass
  (model, thinking, tools, turns, tokens and time limits all configurable).
- `run.command`: double-clickable menu (status/check/full/vibe/report/accept/
  theme/tests/install/…) that works without a TTY contract surprises.
- `bin/status-report.sh` + `bin/report-html.sh`: user-facing page — machine
  basis, ACTIONS first (fails before warnings), per-section tables with
  Recommendation/Why/Links/Fix-by, health dashboard, delta since last run,
  accepted-risks register; HTML is one file, zero JavaScript, shadcn-style CSS
  tokens, light/dark/auto theme (`bin/theme.sh` + in-page CSS-only toggle).
- `reports/latest.json`: machine-basis record for the next AI run (serial
  redacted to a sha256 machine key).
- `bin/list-checks.sh` + `docs/checks.md`: the check list is generated from the
  spec (`docs/daily-agent.md` §5), never hand-edited.
- `install.sh` (check/setup/--install-missing), `bin/effective-config.sh`,
  `config.example.json` (self-commenting), `bin/notify.sh`, `bin/theme.sh`.
- `bin/run-tests.sh`: 28 tests (T-01…T-28) — syntax, spec↔code drift, generated
  docs freshness, CLI contracts, config precedence, gitignore/secret/privacy
  lints, Markdown style lint, report artifacts, fixture-based locks for the
  security checks, fresh-clone end-to-end. All mutation-tested.
- Docs: README, requirements (EARS + Gherkin), architecture, tests, bug history,
  prior art, contributing, attributions, MIT LICENSE.

### Changed in v1.0.0

- Reports are data, never instructions: every row says who can act (agent vs
  user); OK rows never carry a "fix by".

### Fixed in v1.0.0

- Audit-corrected checks that measured nothing or the wrong thing (XProtect
  version, SIP "custom configuration", launch-agent surfaces, Retired crash
  reports, tmutil header as a snapshot, user-domain login-hook read) — each now
  locked by a dedicated regression test.

## v1.0.1 — 2026-11-29

Bugfix only: the release tooling. No check, CLI, schema or config change.

### Fixed in v1.0.1

- `bin/release.sh` Phase 3 printed a false `FAIL commit — nothing to commit?`
  when the user had already committed the release entry in `docs/releases.md`;
  it now only commits when the file actually changed and reports PASS
  "already committed" otherwise (seen live while cutting v1.0.0).
- `bin/list-checks.sh`: the generated `docs/checks.md` footer no longer
  carries a date, so T-03 (generated file in sync with the spec) stops
  failing every new day.

## v1.1.0 — 2026-11-29

One site for everything you read: every page — the report, the README, every
doc — is single-file HTML in `html/`, with an index, and `reports/` keeps the
sources. Plus GFS retention so the archive cannot grow forever, a menu
organised by who is asking, and a theme that follows the hour.

### Added in v1.1.0

- `bin/build-html.sh`: builds the whole site under `html/` — `index.html`,
  `latest.html`, the archived `status-*.html` and `agent-*.html` pages,
  `help.html` and one page per tracked `.md`. Skips `local/` and
  `local.example/`.
- `bin/retention.sh`: GFS rotation of `reports/` and `html/` — the newest
  snapshot of each of the last 14 days, 8 ISO weeks and 12 months, and the
  newest snapshot of **every year, kept forever**. Windows counted back from
  the run, per family, never touching `latest.*`, `index.html`, `help.html` or
  a doc page. Tunable in `config.json` → `retention.*`; the yearly tier is
  deliberately not configurable.
- `bin/render-md.sh`: generic `.md` → single-file `.html` with the palette, a
  link map so docs link to each other's pages, plain text instead of dead
  links, and a back-link to the index on every page.
- Menu: 17 options in three labelled sections — EVERYDAY (1–7), ADMIN (8–12),
  DEVELOPER (13–17) — with the new `site`, `prune` and `release` actions.
- Theme: one CSS-only `◐ theme` control in the top-right corner of **every**
  page; `auto` is light 07:00–18:59 and dark otherwise, decided when the page
  is rendered. `bin/theme.sh` accepts `l`, `d` or `a`, saves `config.json` →
  `report.theme` and re-renders all of `html/`, so the choice holds across
  pages and later runs.
- Report options hand the page over: menu 1, 2 and 3 (and `./run.command status
  open`, `fast open`, `report open`) open `html/latest.html` /
  `html/agent-<date>.html`. Without a terminal — or with `MYMAC_NO_OPEN=1` —
  the path is printed instead.
- Tests T-29 (GFS rotation), T-29b (html/ rotation keeps the doc pages), T-30
  (the site), T-31 (no dead links), T-32 (auto follows the hour), T-33 (the
  report options hand over the page), T-34 (table cells keep their pipes).

### Changed in v1.1.0

- **Output layout:** every `.html` moved from `reports/` to `html/`; `reports/`
  keeps the `.md` and `.json`. `bin/build-html.sh` migrates or drops any page
  left in `reports/`, so an upgraded install cannot end up with a stale copy.
- `install.sh`: a user needs macOS, `jq` and `python3`; `git` is a developer
  requirement behind `--dev` and is only ever reported as information
  otherwise.
- `bin/status-report.sh`: writes `html/status-<stamp>.html` +
  `html/latest.html`, rebuilds the site after every run and prints the site
  path.
- `bin/help.sh`: builds the site and opens the index (`--page` for one page).
- Docs: README rewritten around the two folders, plus `docs/tests.md`,
  `docs/architecture.md`, `docs/requirements.md` (REQ-RPT-22…29, REQ-
  INS-01/06, REQ-LCH-07/08) and `docs/prior-art.md` (markdown renderers
  considered).

### Fixed in v1.1.0

- `bin/status-report.sh` could exit 0 — "all green" — when jq failed while
  counting findings, because an empty string was compared as a number. It now
  exits 3.
- A table cell holding a shell command with pipes (`\|`, the SEC-13 row of the
  agent report) was split into extra columns and tore the table apart; both
  renderers now split on unescaped pipes only, never inside `code`, and pad
  short rows.
- `bin/run-tests.sh` T-09 no longer fails on a machine with a single `reports/`
  run (the delta assertion needs two), and the theme switch re-renders the doc
  pages too.

## v1.2.0 — 2026-11-29

The release where the analysis started working, and where its cost became a
measurement instead of a guess. Stage 2 had never once produced a report
unattended; it now does, on a model chosen by numbers, inside a budget that
holds. The security check stopped comparing the machine against builds Apple
ships to other Macs.

### Added in v1.2.0

- `bin/schedule.sh` + `bin/scheduled-run.sh`: one hourly launchd job
  (`local.mymac.health`) with **two independent cadences** — `checks` (free,
  daily by default) and `agent` (tokens, `off` by default). launchd does not
  fire a missed `StartCalendarInterval` while the Mac is off, so the tick is
  hourly and dumb and the decision lives in shell where it can be tested.
- `bin/bench-models.sh`: runs stage 2 once per model on identical input (one
  checks JSON, same prompt, same 15 turns / 400,000 tokens / 900 s, same tools)
  and prints the cost/quality table. The default is now argued from numbers in
  spec §12, on **uncached** tokens — the ones billed at full price.
- `bin/models.sh`: the models this build offers, from the CLI's own catalogue,
  plus a one-call probe. The installer probes the choice and **refuses** a model
  that does not answer; the catalogue has advertised one the API rejects.
- `bin/score-report.sh`: grades a stage-2 report on structure, provenance,
  coverage, facts, precision, counts and action — so "this report is better"
  is a
  number with a rubric behind it.
- `bin/allowlist.sh`: the listener / launch-agent / brew-doctor sets and their
  diff against `state/allowlists.json`. `CFG-04` had advertised exactly this
  while emitting disk free; it now compares something.
- `.vibe/skills/improve-mac-health/`: menu option 4 opens Vibe with the newest
  report and this skill loaded. The skill makes the session answer with an offer
  — what it can do itself, what needs the user — detail each action's why and
  how, and verify with the scripts before and after.
- Report basis: `machine.board` (the platform code) and `machine.device_url`
  (the AppleDB page for the model), alongside the model and identifier.
- Tests T-37…T-51: BKP-02's five cases, CFG-04's real diff, the two cadences and
  the generated plist, thinking/tool names, budget and artefact contract, the
  model catalogue, the scorer rubric, VUL-01's device scoping, the parity guard
  (T-50) and the benchmark's dry run (T-51).

### Changed in v1.2.0

- **`VUL-01` compares builds per hardware family.** Apple ships one build per
  Mac family for one version (27.2.1 is 26B131, 26B7131 and 26B8132 at once), so
  SOFA's `.Latest.Build` is whichever posted last, not what the machine
  receives. The check now scopes the expected build to the machine's platform
  code from
  `SecurityReleases[].Builds[].SupportedDevices`, and `board_code()` in
  `bin/lib-config.sh` is the single reader of that code.
- **The stage-2 default is `deepseek-v4-1-flash-1017`** at thinking `off`, with
  15 turns / 400,000 tokens / 900 s. The previous default could not finish:
  `low` reasoning is a HTTP 400 on that model, `web_search` is not a tool this
  build exposes (it is `connector_web_search_web_search`), and 60,000 tokens ran
  out at the second turn. A run that exits 0 without writing a report is now a
  failure.
- Menu: 18 options in three sections — EVERYDAY (1–8), ADMIN (9–14), DEVELOPER
  (15–18) — with `schedule` added and Vibe moved into the everyday group.
- `run.command` option 14 answers the question the launcher used to leave open:
  install, status or remove the automatic run, with a per-cadence choice of
  daily / weekly / monthly and the model.

### Fixed in v1.2.0

- `BKP-02` no longer reports `0.0% of 0 GiB` on the first backup of the day; an
  in-progress backup is progress, and a blind `latestbackup` is `unverified`.
- `CFG-04` was a placeholder emitting `df -h` — a duplicate of `HLT-01` that
  read as a monitored allowlist. It diffs the sets now.
- `socketfilterfw` is called by full path: there is no bare command on this OS.
- `docs/checks.md` no longer stamps a date into its footer (it made the
  generated file differ on every run).
- The README menu table was missing option 14 and shifted by one after it; the
  stage-2 environment table documented four defaults that had all changed.
- `docs/requirements.md` no longer specifies the retired model, thinking level
  and tool name as the contract.

## v1.3.0 — 2026-11-30

The DNS check becomes real and auditable, and the published documentation is
de-personalized so other users can adopt the repo as-is.

### Added in v1.3.0

- **SEC-14 classifies DNS resolvers** instead of only detecting a local
  proxy: every `scutil --dns` nameserver is read as filtering (`pass`), known
  non-filtering (`warn`) or not on the known-providers list (`info`, with the
  resolver named and verification guidance pointing at the references).
- **`dns-providers.yaml`** — the resolver table as data, the one file
  contributors edit (26 entries: addresses, anycast, DoH endpoint, what it
  blocks, source). **`bin/dns-classify.py`** parses it strictly — a malformed
  edit fails loudly and the check degrades to `unverified`, never a guess.
- **`docs/dns-providers.md`** — the same table documented per provider with a
  source link, DoH endpoints as a column, and an "If your resolver is not on
  this list" guide. T-53 keeps the YAML and the document in sync; T-52 pins
  fourteen classification cases. The suite is now **53 tests**.
- Reference sources recorded in `ATTRIBUTIONS.md`: the AdGuard DNS providers
  KB, the curl DNS-over-HTTPS wiki, dnsprivacy.org.

### Changed in v1.3.0

- All published docs and scripts speak to "the user"/"you" instead of
  "the owner": approval tiers, Fix-by values, report legend, and the
  `local/user-preferences-and-decisions.md` / `state/user-confirmations.txt`
  renames. `MYMAC_*` env vars keep their name (interface, not prose).

### Fixed in v1.3.0

- `docs/checks.md` tables rendered as plain text: the generated separator row
  had 10 cells under a 9-column header. The separator is derived from the
  header now, and T-27 enforces table structure (header/separator/rows share
  one cell count) across every tracked .md — which also caught five more
  malformed tables (daily-agent.md, architecture.md, bug-history.md,
  requirements.md). See `docs/bug-history.md`.
- Menu/docs drift: run.command option 10 duration, README menu table and
  cross-references; stale "launchd job not installed" claims corrected.

## Register

| Version | Date | Highlights | Tag |
|---|---|---|---|
| v1.0.0 | 2026-11-28 | first public release: 63 checks, report page, 28 tests | v1.0.0 |
| v1.0.1 | 2026-11-29 | release.sh Phase-3 false FAIL + checks.md date footer fixed | v1.0.1 |
| v1.1.0 | 2026-11-29 | html/ site with an index, GFS retention, 17-option menu, hour-based theme | v1.1.0 |
| v1.2.0 | 2026-11-29 | stage 2 works and its model is measured; two schedule cadences; VUL-01 scoped per hardware family; report names model, board and AppleDB; 51 tests | v1.2.0 |
| v1.3.0 | 2026-11-30 | SEC-14 classifies DNS resolvers from the contributor-editable `dns-providers.yaml` (`docs/dns-providers.md` documents it with sources); docs de-personalized for publication; table-rendering fix plus the new T-27 table rule; 53 tests | v1.3.0 |
