# Requirements

**Status:** implemented and verified on the reference Mac, 2026-11-28. **How to
read this file:** each capability is one user story, followed by a one-paragraph
summary, the requirements in **EARS** syntax, and **Gherkin** acceptance
criteria. Every Gherkin step names the real command, so the scenarios can be
executed as written.

**EARS templates used**

| Type | Template |
|---|---|
| Ubiquitous | The `<system>` shall `<response>` |
| Event-driven | WHEN `<trigger>` THE `<system>` SHALL `<response>` |
| State-driven | WHILE `<state>` THE `<system>` SHALL `<response>` |
| Unwanted behaviour | IF `<trigger>` THEN THE `<system>` SHALL `<response>` |
| Optional feature | WHERE `<feature>` THE `<system>` SHALL `<response>` |

---

## US-10 — One commented file for every variable

**User story:** As a user of the published repo, I want all tunables in a
single, self-explaining file, so that I can configure the agent without reading
the scripts.

**Summary:** `config.example.json` is the committed, fully commented template
(docs live in reserved `"_comment"` keys, so the file stays valid JSON); the
user copies it to `config.json`, which is gitignored. Resolution order is
environment variable > `config.json`
> built-in default. `bin/effective-config.sh` prints the resolved values and
> validates the file.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-CFG-01 | Ubiquitous | The repo shall ship `config.example.json` with a `"_comment"` key on every section explaining what it controls. |
| REQ-CFG-02 | Ubiquitous | The `.gitignore` shall list `config.json`. |
| REQ-CFG-03 | State-driven | WHILE `config.json` exists and is valid JSON, THE scripts SHALL read their values from it. |
| REQ-CFG-04 | Unwanted behaviour | IF `config.json` is not valid JSON, THEN `bin/effective-config.sh` SHALL exit 1 and print the parse error, and the scripts SHALL fall back to built-in defaults. |
| REQ-CFG-05 | Ubiquitous | For every configurable value, an environment variable shall take precedence over `config.json`, which shall take precedence over the built-in default. |
| REQ-CFG-06 | Ubiquitous | `bin/effective-config.sh` shall print the resolved value of every key. |
| REQ-CFG-07 | Optional feature | WHERE `checks.skip` lists a check ID, THE stage-1 script SHALL emit no row for that check. |
| REQ-CFG-08 | Unwanted behaviour | IF the current time is inside `notify.quietHours`, THEN `bin/notify.sh` SHALL NOT deliver the notification unless the message starts with a prefix in `notify.quietHoursExcept`, and SHALL exit 0 either way. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Configuration
  Scenario: Defaults without a config file
    Given no config.json exists
    When ./run.command config runs
    Then it prints the built-in defaults and exits 0

  Scenario: File values are used
    Given config.json sets agent.model to "cfg-model"
    When ./run.command config runs
    Then the printed agent.model is "cfg-model"

  Scenario: Environment wins over the file
    Given config.json sets agent.model to "cfg-model"
    When MYMAC_AGENT_MODEL=env-model ./run.command config runs
    Then the printed agent.model is "env-model"

  Scenario: Invalid JSON is reported
    Given config.json is not valid JSON
    When ./run.command config runs
    Then it exits 1 and prints the parse error

  Scenario: Skipped checks emit no row
    Given checks.skip contains "SEC-05"
    When bin/daily-check.sh runs
    Then the JSON report contains no SEC-05 row

  Scenario: Quiet hours suppress, P0 does not
    Given notify.quietHours covers the current time
    When bin/notify.sh "t" "hello" runs
    Then no notification is delivered and the exit code is 0
    When bin/notify.sh "t" "P0: disk failure" runs
    Then the notification is delivered
```

**Out of scope, deliberately not implemented:** `VUL-02`…`VUL-05`, `UPD-02`, the
`SEC-16` baseline diff (stage 2/state owns it), launchd scheduling, any
auto-fix, passwordless `sudoers`, `curl | bash` distribution. See
`docs/daily-agent.md` §13.

---

## US-01 — Deterministic health checks (stage 1)

**User story:** As the owner of a Mac, I want a script that measures my
machine's health with plain system commands, so that I get reproducible facts
instead of an AI's recollection.

**Summary:** `bin/daily-check.sh` runs 63 read-only checks across security,
updates, vulnerabilities, hardware, backup, services and configuration, and
writes them as JSON plus a human log. It never needs `sudo`, never changes the
machine, runs on `/bin/bash` 3.2 with only `jq` and `curl` added, and finishes
in about 20 seconds.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-CHK-01 | Ubiquitous | The stage-1 script shall execute only read-only commands and shall never invoke `sudo`. |
| REQ-CHK-02 | Ubiquitous | The stage-1 script shall write one JSON report to `reports/checks-<stamp>.json` and append one summary line plus the non-green rows to `logs/daily-check.log`. |
| REQ-CHK-03 | State-driven | WHILE running on macOS with `/bin/bash` 3.2, `jq` and `curl` present, THE stage-1 script SHALL complete in under 60 seconds. |
| REQ-CHK-04 | Unwanted behaviour | IF a tool needed by a check is missing, THEN THE stage-1 script SHALL record that check as `unverified` with the command the owner can run, and SHALL NOT report it as `pass`. |
| REQ-CHK-05 | Ubiquitous | The stage-1 script shall exit `0` when all checks pass, `1` when warnings exist, `2` when failures exist, and `3` when it cannot run. |
| REQ-CHK-06 | Ubiquitous | Every check shall have a stable ID, a command and a pass condition, and the ID shall never be reused after retirement. |
| REQ-CHK-07 | Optional feature | WHERE the `--quiet` flag is given, THE stage-1 script SHALL print nothing to stdout and SHALL still write the JSON and the log. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Stage 1 health checks
  Scenario: All checks pass
    Given a machine where every check passes
    When bin/daily-check.sh runs
    Then it exits 0
    And reports/checks-<stamp>.json contains 63 checks with status "pass" or "info"

  Scenario: Warnings only
    Given a check with status "warn"
    When bin/daily-check.sh runs
    Then it exits 1

  Scenario: Failures present
    Given a check with status "fail" (e.g. BKP-01, no off-machine backup)
    When bin/daily-check.sh runs
    Then it exits 2
    And the failing IDs are printed on stdout and in logs/daily-check.log

  Scenario: A required tool is missing
    Given curl is not on PATH
    When bin/daily-check.sh runs
    Then VUL-01 is recorded as "unverified"
    And the exit code is not 3

  Scenario: Quiet mode
    When bin/daily-check.sh --quiet runs
    Then stdout is empty
    And reports/checks-<stamp>.json and logs/daily-check.log are written
```

---

## US-02 — Apple release currency as a measured fact (`VUL-01`)

**User story:** As the owner, I want to know whether my macOS version *and
build* are the newest Apple ships **for this model of Mac**, so that real
build-level drift is caught without a web search — and so that a build belonging
to a different hardware family is never reported as something I am missing.

**Summary:** one request to the SOFA feed
(`sofafeed.macadmins.io/v2/macos_data_feed.json`) is compared against `sw_vers`,
producing a deterministic `VUL-01` row with the CVE count and the
actively-exploited count of the newest release. Apple ships a separate build per
Mac family for one version, so the comparison is scoped to the platform code of
*this* Mac: SOFA's `SecurityReleases[].Builds[]` maps each build to its
`SupportedDevices`, and only the build carrying this Mac's code can be expected
here. Offline degrades to `unverified`, never to a guess.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-VUL-01 | Ubiquitous | The stage-1 script shall request the SOFA feed at most once per run with a timeout of 12 seconds. |
| REQ-VUL-02 | Ubiquitous | The stage-1 script shall compare the installed `ProductVersion` and `Build` against the newest release for the installed major version, and shall compare the build only against the build SOFA scopes to this Mac's platform code. |
| REQ-VUL-06 | Ubiquitous | The stage-1 script shall read this Mac's platform code from `ioreg -rd2 -c IOPlatformExpertDevice` (overridable with `MYMAC_PLATFORM_CODE`) and shall never treat a build scoped to another platform code as drift. |
| REQ-VUL-07 | Unwanted behaviour | IF the installed build is not listed for this Mac's platform code in any release of the installed major, THEN THE stage-1 script SHALL emit `VUL-01` as `unverified` naming the build and the platform code, instead of guessing either way. |
| REQ-VUL-03 | Unwanted behaviour | IF the feed is unreachable or returns invalid JSON, THEN THE stage-1 script SHALL emit `VUL-01` as `unverified` with the owner's command. |
| REQ-VUL-04 | Optional feature | WHERE `MYMAC_SOFA_URL` is set, THE stage-1 script SHALL use it as the feed URL. |
| REQ-VUL-05 | Ubiquitous | The `VUL-01` row shall state the CVE count and the actively-exploited count of the newest release, and the release date. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Apple release currency (VUL-01)

  Scenario: Fully current
    Given the installed version and build equal the newest SOFA release
    When bin/daily-check.sh runs
    Then VUL-01 has status "pass"

  Scenario: On this Mac's build for the newest release
    Given the newest release spans several builds, one per hardware family
    And the installed build is the one SOFA scopes to this Mac's platform code
    When bin/daily-check.sh runs
    Then VUL-01 has status "pass"
    And the expected column names that same build
    And the detail says the release's CVEs are already fixed

  Scenario: Same version, a build of another hardware family
    Given the installed version equals the newest release
    And the installed build is scoped to a different platform code
    When bin/daily-check.sh runs
    Then VUL-01 has status "info"
    And the detail names the build this Mac would receive
    And VUL-01 never has status "warn" for a same-version build

  Scenario: Behind for this Mac's family
    Given the installed build is the newest build for this Mac in an older release
    And the newest release carries an exploited CVE
    When bin/daily-check.sh runs
    Then VUL-01 has status "fail"

  Scenario: Behind for this Mac's family, no exploited CVE
    Given the installed build is the newest build for this Mac in an older release
    And the newest release carries no exploited CVE
    When bin/daily-check.sh runs
    Then VUL-01 has status "warn"

  Scenario: Installed build unknown to the feed
    Given the installed build appears in no release for this Mac's platform code
    When bin/daily-check.sh runs
    Then VUL-01 has status "unverified"

  Scenario: Feed unreachable
    Given MYMAC_SOFA_URL points at an unreachable address
    When bin/daily-check.sh runs
    Then VUL-01 has status "unverified"

```

## US-03 — Owner-facing status report

**User story:** As the owner, I want one page that tells me the state of
security, backup and performance plus what to do about it, so that I can decide
in under a minute.

**Summary:** `bin/status-report.sh` renders the newest stage-1 JSON into four
blocks (security & hardening, backup, performance & capacity, services &
configuration), each a markdown **table with a header row** — Status, ID, Check,
Value, Expected, **Recommendation**, **Fix by** (`agent` = safe unprivileged
reversible fix the agent can prepare; `owner` = needs sudo/GUI/decision) — plus
a health score, a delta against the previous run, the owner's checklist
progress, and an actions table (with severity, observed state, recommendation,
fix-by and verification command). It saves `reports/status-<stamp>.md` and, in
the `html/` site, `html/status-<stamp>.html` (single file, no JavaScript) with
the stable aliases `reports/latest.md` / `html/latest.html`, plus
`html/index.html` and one page per tracked doc. `bin/daily-run.sh`
regenerates them after stage 1, so the latest status always has the same path.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-RPT-01 | Ubiquitous | The report shall render the newest stage-1 JSON into the four blocks and SHALL label every row with status, ID, check label, value and expected value. |
| REQ-RPT-02 | Ubiquitous | The report shall print a health score of `round(100 × (pass + 0.6·warn + 0.4·unverified) / scored)` where scored excludes `info` rows and accepted risks. |
| REQ-RPT-03 | State-driven | WHILE more than one `reports/checks-*.json` exists, THE report SHALL print a "changed since" section listing rows that became worse or were resolved. |
| REQ-RPT-04 | Ubiquitous | The report shall write its output to `reports/status-<stamp>.md` and SHALL print that path. |
| REQ-RPT-10 | Ubiquitous | The report shall also write `reports/status-<stamp>.html` (one file, zero `<script>` tags, a visible "data, not instructions" notice) and SHALL copy both formats to `reports/latest.md` and `reports/latest.html`. |
| REQ-RPT-11 | Optional feature | WHERE `config.json` sets `report.formats` to a list not containing `html`, THE report SHALL NOT write the HTML file. |
| REQ-RPT-12 | Ubiquitous | The report SHALL also write `reports/report-<stamp>.json` and the alias `reports/latest.json`: a machine-basis record (report_id, generated_at, schema_version, collector_version, machine, os, posture, patch, result, redacted pii, and the full checks array) that the next AI run reads. |
| REQ-RPT-13 | Unwanted behaviour | The report JSON and the reports SHALL NOT contain the raw serial or hardware UUID; the machine SHALL be identified only by `machine_key` = sha256(serial+UUID). |
| REQ-RPT-30 | Ubiquitous | The machine basis SHALL name the hardware: the marketing model with its identifier, the board (platform code from `board_code()`), and a link to the public device database page for this model (`https://appledb.dev/device/<model>.html?filter=release`), built from the identifier so it follows the machine it runs on. Both the report JSON (`machine.board`, `machine.device_url`) and the md and html basis SHALL carry them. |
| REQ-RPT-14 | Ubiquitous | Report tables (md and html) SHALL carry status icons: ✓ green for pass, ⚠ yellow for warn, ✖ red for fail, ? for unverified, ℹ for info; the HTML SHALL render the machine basis as a header card above the sections. |
| REQ-RPT-15 | Unwanted behaviour | WHERE a check's status is pass, THE report's Fix by cell SHALL be `—` (nothing to fix). |
| REQ-RPT-16 | Ubiquitous | Every spec row and the report tables SHALL carry a **Why** (why the check matters) and **Links** — a how-to and a verifiable source URL; the HTML SHALL render them as anchors. |
| REQ-RPT-17 | Unwanted behaviour | The machine basis SHALL distinguish a readable negative (`not enrolled`) from a genuinely unreadable value (`unknown`); `?` SHALL only mark the latter. |
| REQ-RPT-18 | Unwanted behaviour | Every table row SHALL have the same column count as its header (escaped `\|` in cells); empty sections SHALL print an "all matching checks pass" row; section titles like CHANGED SINCE SHALL use a readable date. |
| REQ-RPT-19 | Ubiquitous | The report SHALL put ACTIONS (what needs changing now) immediately below the machine basis, and the HTML header SHALL render a dashboard: score badge + per-status count chips. |
| REQ-RPT-20 | Ubiquitous | The HTML report SHALL use the full page width with non-wrapping status/ID/fix-by/link cells. Every report section SHALL list all its checks, one row each. |
| REQ-RPT-27 | Ubiquitous | EVERY page in `html/` (report, README, each doc, the index) SHALL carry the same palette control in the top-right corner: a CSS-checkbox toggle that flips that page to the other palette — zero JavaScript, no external asset. |
| REQ-RPT-28 | Ubiquitous | `auto` SHALL mean light from 07:00 to 18:59 and dark otherwise, decided from the hour at render time, and both renderers SHALL agree on the palette for the same hour. |
| REQ-RPT-29 | Ubiquitous | The palette choice SHALL be durable and site-wide: `bin/theme.sh` (menu option 5, accepting `l`, `d`, `a` or the full word) SHALL write `config.json` → `report.theme` and re-render every page, so a choice made once applies to every page and to later runs; `--no-save` SHALL re-render without writing the config. |
| REQ-RPT-21 | Ubiquitous | The HTML SHALL be themed with CSS design tokens (custom properties, light/dark palettes — the shadcn/ui approach, MIT) and SHALL print the health summary exactly once (dashboard; not repeated as a header paragraph). |
| REQ-ATT-01 | Ubiquitous | The repo SHALL contain `ATTRIBUTIONS.md` listing every external project/data source used, what was taken, and its license; the README SHALL link it. |
| REQ-RPT-05 | Optional feature | WHERE `--no-refresh` is given, THE report SHALL NOT run stage 1 and SHALL render the newest existing JSON. |
| REQ-RPT-06 | Optional feature | WHERE `--quiet` is given, THE report SHALL print only the path of the written file. |
| REQ-RPT-07 | Ubiquitous | The action list shall carry each finding's severity and the verification command taken from the checklist spec. |
| REQ-RPT-08 | State-driven | WHILE `local/hardening-and-maintenance.md` exists, THE report SHALL print its checkbox progress per phase; otherwise it SHALL say the checklist is absent. |
| REQ-RPT-09 | Ubiquitous | The report shall use the stage-1 exit-code contract, counting accepted risks as neither warn nor fail. |
| REQ-RPT-22 | Ubiquitous | The report SHALL end by applying GFS retention to `reports/`: it SHALL keep the newest snapshot of each of the last 14 days, the last 8 ISO weeks and the last 12 months, and SHALL never delete the newest snapshot of any year present — so one report per year survives forever. Windows SHALL be counted back from the day of the run, not from the data, and selection SHALL be per family (`checks-*`, `report-*`, `status-*` md+html as one unit, `YYYY-MM-DD.md`). `latest.*` and `help.html` SHALL never be deleted. A retention failure SHALL NOT fail the report. |
| REQ-RPT-23 | Ubiquitous | Every HTML page SHALL live in `html/`: the status report (`status-<stamp>.html` plus the alias `latest.html`), `help.html` (README), one page per tracked `.md`, and an `index.html` that links all of them. Each page SHALL be a single file with zero `<script>` tags, and each page other than the index SHALL carry a link back to `index.html`. |
| REQ-RPT-25 | Ubiquitous | The status report SHALL link to `index.html` and `help.html`, and links between docs SHALL be rewritten to the rendered pages (a `.md` link in one doc becomes the matching `.html` page), so no link inside `html/` dead-ends. |
| REQ-RPT-26 | Unwanted behaviour | The site builder SHALL NOT publish `local/` or `local.example/`: those hold this machine's private notes and their templates. |
| REQ-RPT-24 | Optional feature | WHERE `config.json` sets `retention.daily`, `.weekly` or `.monthly`, THE rotation SHALL use those window sizes; WHERE `retention.enabled` is `false`, THE report SHALL delete nothing. The yearly tier SHALL NOT be configurable. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Status report
  Scenario: Fresh report
    When ./run.command status runs
    Then it runs stage 1 first
    And prints "health N/100"
    And writes reports/status-<stamp>.md
    And exits 2 while BKP-01 and BKP-02 fail

  Scenario: Nothing measured
    When bin/status-report.sh --no-refresh runs
    Then no new reports/checks-*.json is created
    And the newest existing JSON is rendered

  Scenario: Delta
    Given two consecutive checks-*.json files with different statuses for a check
    When bin/status-report.sh --no-refresh runs
    Then the "CHANGED SINCE" section lists that check as "worse" or "resolved"

  Scenario: Quiet mode
    When bin/status-report.sh --quiet runs
    Then stdout is exactly one line: the path of reports/status-<stamp>.md

  Scenario: Latest aliases and the HTML site
    When bin/status-report.sh --no-refresh runs
    Then reports/latest.md and html/latest.html exist
    And html/index.html links the report and every doc page
    And html/latest.html contains no "<script"
    And html/latest.html contains "data, not instructions" and href="index.html"

  Scenario: Every run refreshes the latest page
    When bin/daily-run.sh --no-agent runs
    Then reports/latest.md and reports/latest.html are newer than before the run
    And the exit code is still the stage-1 code

  Scenario: Retention keeps a report per year forever
    Given reports/ holds checks files from 2024, 2025 and every day of November 2026
    When bin/retention.sh --now 2026-11-20-1200 --daily 14 --weekly 8 runs
    Then the newest file of 2024, of 2025 and of 2026 still exists
    And the daily window keeps one snapshot per day for the last 14 days
    And html/latest.html, html/index.html and the doc pages are untouched

  Scenario: A dry run deletes nothing
    When bin/retention.sh --dry-run runs
    Then it prints what would be deleted
    And the number of files in reports/ is unchanged

  Scenario: One palette for the whole site
    When bin/theme.sh d runs
    Then config.json carries report.theme = "dark"
    And html/latest.html, html/help.html and html/index.html all render dark
    And every page still has the top-right theme toggle and zero <script>

  Scenario: Auto follows the day
    Given the page is rendered at 03:00
    Then the palette is dark
    And rendering the same page at 12:00 gives light

  Scenario: The basis says which Mac this is
    When bin/status-report.sh writes the report
    Then the machine basis names the model and its identifier
    And it names the board (platform code)
    And it links the AppleDB page for that identifier
    And the report JSON carries the same board and link

  Scenario: The report is one click from its documentation
    When bin/status-report.sh writes reports/latest.html
    Then html/help.html exists and contains no "<script"
    And html/latest.html contains href="help.html"
```

---

## US-04 — Accepted risks

**User story:** As the owner, I want to record a risk I consciously accept, so
that the report stops nagging me about it without deleting the check.

**Summary:** `state/accepted-risks.txt` holds one `ID  # reason — accepted
<date>` per line. Accepted rows leave the action list and the score but are
always counted on screen.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-ACC-01 | Optional feature | WHERE `--accept <ID> "<reason>"` is given, THE report SHALL append `ID  # reason — accepted <date>` to `state/accepted-risks.txt` and SHALL exit 0. |
| REQ-ACC-02 | Unwanted behaviour | IF the given ID is not a check in the newest JSON, or is already accepted, THEN THE report SHALL exit 64 and SHALL NOT write anything. |
| REQ-ACC-03 | Ubiquitous | Accepted findings shall be excluded from the action list and from the health score, and their count shall be printed in an "ACCEPTED RISKS" block. |
| REQ-ACC-04 | Ubiquitous | The checks themselves shall keep running and keep their status. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Accepted risks
  Scenario: Accept a finding
    When bin/status-report.sh --accept SEC-05 "low risk on this LAN" runs
    Then state/accepted-risks.txt contains "SEC-05  # low risk on this LAN"
    And the exit code is 0

  Scenario: Duplicate
    Given SEC-05 is already in state/accepted-risks.txt
    When bin/status-report.sh --accept SEC-05 "again" runs
    Then it exits 64 and prints "already accepted"

  Scenario: Unknown ID
    When bin/status-report.sh --accept NOPE-99 "x" runs
    Then it exits 64 and writes nothing

  Scenario: Report reflects the acceptance
    Given SEC-05 is accepted
    When bin/status-report.sh --no-refresh runs
    Then SEC-05 is not in the ACTIONS section
    And an "ACCEPTED RISKS" block shows SEC-05 with count 1
```

---

## US-05 — Bounded AI analysis (stage 2)

**User story:** As the owner, I want an AI pass over the facts that judges
severity, researches what the scripts cannot know, and notifies me only when
something needs doing, so that the analysis is useful and cheap.

**Summary:** `bin/daily-run.sh` runs stage 1, then `vibe --prompt-file
prompts/daily-agent.md` headless with `--approval-policy auto-approve`, a model
chosen by measurement (`bin/bench-models.sh`, spec §12) at the cheapest
reasoning level that model accepts, a four-tool allowlist, and hard budgets
(15 turns, 400,000 tokens, 900 s). Writes are confined to `reports/`, `state/`,
`logs/` and at most one `local/maintenance-log.md` entry. Green days are silent.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-AGT-01 | Ubiquitous | The daily runner shall execute stage 1 and then stage 2, logging both exit codes to `logs/daily-run.log`. |
| REQ-AGT-02 | Ubiquitous | Stage 2 shall run with `--max-turns 15`, `--max-tokens 400000` and `--time-limit 900`, each overridable by an environment variable. |
| REQ-AGT-03 | Ubiquitous | Stage 2 shall run with `--model` from `agent.model` (default `zai-glm-5-3-flash`, an owner decision recorded in the spec's §12), `--thinking` at the cheapest level that model's catalogue entry lists, and `--enabled-tools` limited to `read_file`, `write_file`, `bash` and `connector_web_search_web_search`. |
| REQ-AGT-12 | Ubiquitous | The shipped default model SHALL be the owner's decision, recorded with its measured cost in the spec's §12, even where that cost is not the table's minimum. |
| REQ-AGT-10 | Unwanted behaviour | IF the chosen model does not answer a one-call probe, THEN the launcher SHALL refuse to save it and name another choice, because the CLI's catalogue can advertise a model the API refuses. |
| REQ-AGT-11 | Ubiquitous | The default model SHALL be justified by `bin/bench-models.sh` output recorded in the spec's §12 on **uncached** tokens, and a challenger SHALL replace it only when a second run lands at or below the incumbent's uncached spend with an equal or higher report score. |
| REQ-AGT-04 | Ubiquitous | Stage 2 shall write only to `reports/`, `state/`, `logs/` and at most one entry in `local/maintenance-log.md`. |
| REQ-AGT-05 | Unwanted behaviour | IF stage 2 attempts `sudo` or changes system state, THEN THE prompt shall forbid it and the run shall treat it as a failure. |
| REQ-AGT-06 | Unwanted behaviour | IF stage 1 exits 3, or stage 2 exits non-zero, THEN THE runner SHALL send exactly one notification and exit with that code. |
| REQ-AGT-07 | Optional feature | WHERE `--no-agent` is passed or `MYMAC_SKIP_AGENT=1`, THE runner SHALL skip stage 2 and exit with the stage-1 code. |
| REQ-AGT-08 | State-driven | WHILE no finding needs the owner's attention, THE agent SHALL send no notification. |
| REQ-AGT-09 | Event-driven | WHEN the stage-2 turn or token budget is exhausted, THE runner SHALL stop the run, send exactly one notification, and exit non-zero. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Stage 2 bounded analysis
  Scenario: Stage 1 only
    When MYMAC_SKIP_AGENT=1 bin/daily-run.sh runs
    Then logs/daily-run.log contains "stage2 skipped"
    And the exit code equals the stage-1 exit code

  Scenario: Budget in the invocation
    When the runner starts stage 2
    Then the vibe arguments include --model and --thinking at a level that
      model lists, --max-turns 15, --max-tokens 400000, --time-limit 900 and
      four --enabled-tools flags

  Scenario: The chosen model cannot answer
    Given bin/models.sh check reports "did not answer" for the chosen id
    When the launcher picks that model
    Then nothing is written to config.json
    And the owner is told to pick another model

  Scenario: Stage 1 cannot run
    Given bin/daily-check.sh exits 3
    When bin/daily-run.sh runs
    Then exactly one notification is sent
    And the exit code is 3

  Scenario: Stage 2 budget exhausted
    Given stage 2 exits non-zero
    When bin/daily-run.sh runs
    Then exactly one notification is sent mentioning the exit code
```

---

## US-06 — Notification channel

**User story:** As the owner, I want at most one short macOS notification when
something needs me, so that I am interrupted without being spammed.

**Summary:** `bin/notify.sh` sends one notification via `osascript`, sanitizes
the strings against AppleScript quoting, caps their length, and uses distinct
exit codes for usage and delivery failure.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-NTF-01 | Ubiquitous | The notifier shall display one macOS notification with the given title and message. |
| REQ-NTF-02 | Ubiquitous | The notifier shall strip `"` and `\` from title and message and shall cap them at 80 and 600 characters. |
| REQ-NTF-03 | Ubiquitous | The notifier shall exit `0` when sent, `1` when `osascript` fails, and `64` on bad usage. |
| REQ-NTF-04 | Ubiquitous | The notification message shall state what is wrong, why it matters, the exact command and where the detail lives, in at most five lines. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Notifications
  Scenario: Bad usage
    When bin/notify.sh runs with no message
    Then it exits 64 and prints the usage line

  Scenario: Sent
    When bin/notify.sh "Mac health agent" "Test" runs
    Then it exits 0

  Scenario: Delivery failure
    Given osascript fails
    When bin/notify.sh "t" "m" runs
    Then it exits 1
```

---

## US-07 — Double-click launcher

**User story:** As the owner, I want to double-click one file in Finder and get
a menu of everything the agent can do, so that I never have to remember a
command.

**Summary:** `run.command` is a bash 3.2 script with a seventeen-option menu in
three sections — everyday, admin, developer:

```text
status|fast|report|vibe|accept|theme|folder|site|help|check|full|notify|install
prune|tests|checks|config|release|menu
```

It needs no `sudo` and no dependencies, refuses to open the menu without a TTY,
and passes the child's exit code through.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-LCH-01 | State-driven | WHILE stdin is a terminal and no argument is given, THE launcher SHALL display the menu. |
| REQ-LCH-02 | Optional feature | WHERE an action argument is given, THE launcher SHALL run that action and exit with its exit code. |
| REQ-LCH-03 | Unwanted behaviour | IF stdin is not a terminal and no argument is given, THEN THE launcher SHALL print usage and exit 64. |
| REQ-LCH-04 | Ubiquitous | The menu shall expose every script capability: status, fast status, raw checks, full run, Vibe session, accept a risk, test notification, latest report, open reports folder, effective configuration, regenerate the checks list, run the regression tests. |
| REQ-LCH-05 | Ubiquitous | The launcher shall be executable and shall require nothing beyond `/bin/bash`. |
| REQ-LCH-06 | Unwanted behaviour | IF a required script is missing or not executable, THEN THE launcher SHALL exit 3 with the `chmod +x` hint. |
| REQ-LCH-07 | Ubiquitous | The menu options that produce a report (machine status, cached status, latest agent report) SHALL show the rendered HTML page in the browser when they finish — `html/latest.html` for the two status options, `html/agent-<date>.html` for the agent report — so the user reads the page, not the raw Markdown. |
| REQ-LCH-08 | State-driven | WHILE no terminal is attached, or WHILE `MYMAC_NO_OPEN=1`, THE launcher SHALL print the page path instead of launching a browser. |
| REQ-LCH-09 | Ubiquitous | The Vibe option SHALL sit in the everyday section, because Vibe is how a user acts on the report: the session SHALL receive the newest report as an `@`-mention and the project skill `.vibe/skills/improve-mac-health/` SHALL be named in the opening prompt, so the advice starts from measured facts and the repo runbook. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Launcher
  Scenario: Menu on a terminal
    When ./run.command runs with no arguments on a TTY
    Then the fourteen options are printed

  Scenario: Action by name
    When ./run.command fast runs
    Then bin/status-report.sh --no-refresh runs
    And the exit code is passed through

  Scenario: No terminal
    When ./run.command runs with stdin redirected from /dev/null
    Then it exits 64 and prints the usage line

  Scenario: Missing script
    Given bin/notify.sh is not executable
    When ./run.command notify runs
    Then it exits 3 and prints the chmod hint
```

---

## US-08 — Privacy: a public agent, a private machine

**User story:** As the owner publishing this repo, I want the agent to be
shareable while every fact about my machine stays on my machine, so that
publishing can never leak my data.

**Summary:** `.gitignore` excludes `local/`, `reports/`, `logs/`, `state/` and
`.DS_Store`; `local.example/` ships empty templates; no tracked file may contain
serials, hardware UUIDs, tokens, account paths or report bodies.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-PRV-01 | Ubiquitous | The `.gitignore` shall list `local/`, `reports/`, `logs/`, `state/` and `.DS_Store`. |
| REQ-PRV-02 | Unwanted behaviour | IF a tracked file would contain a serial number, hardware UUID, token, key, `.env` content, account home path or a machine report body, THEN it SHALL NOT be added; the content belongs in `local/`. |
| REQ-PRV-03 | Ubiquitous | The repo shall ship `local.example/` with a template for each private file. |
| REQ-PRV-04 | State-driven | WHILE `local/` is absent (fresh clone), THE scripts SHALL degrade gracefully and the launcher SHALL print the copy hint on stderr. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Privacy by construction
  Scenario: Ignored paths
    When the .gitignore is read
    Then it contains local/, reports/, logs/, state/ and .DS_Store

  Scenario: Fresh clone
    Given a clone without local/
    When ./run.command status runs
    Then the report renders and the checklist section says no local checklist
    And the copy hint appears on stderr only

  Scenario: Templates
    Given local.example/
    Then it contains machine.md, maintenance-log.md, owner-preferences-and-decisions.md
      and hardening-and-maintenance.md
```

---

## US-09 — English everywhere the owner reads

**User story:** As the owner publishing this repo, I want every user-facing
string in one language, so that the project stays consistent when it is public.

**Summary:** the menu, the reports, the notifications, the scripts' output and
all documentation are English; machine-specific records in `local/` are English
too.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-LNG-01 | Ubiquitous | All user-facing output of the scripts, the launcher, the notifications and the documentation shall be English. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Single language
  Scenario: No Portuguese left in published files
    When AGENTS.md, README.md, run.command, bin/, prompts/, docs/ and local.example/ are scanned
    Then no Portuguese UI words are found
```

---

## US-11 — Automatic regression tests

**User story:** As the owner, I want one command that proves the agent still
works after any change, so that a fix never silently regresses.

**Summary:** `bin/run-tests.sh` runs the suite documented in `docs/tests.md`:
syntax of every script, spec↔stage-1 drift, `docs/checks.md` freshness, launcher
CLI contract, config precedence, gitignore coverage, secret scan, report
artifacts, stage-1 JSON schema, and a fresh-clone end-to-end run in a temp copy,
plus a Markdown style lint over all tracked .md files (T-27) and a privacy
lint over all tracked files (T-28).
The audit locks (T-17…T-22) guard the 2026-11-28 fixes: they scan for corruption
artifacts, validate spec table shape, and run the **real** check blocks from
`bin/daily-check.sh` on fixtures so the fixed parsing logic cannot silently
regress. Every test is read-only on the real machine or runs in a throwaway
clone.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-TST-01 | Ubiquitous | The suite shall print one PASS/FAIL line per test and a summary, and SHALL exit 0 only when all tests pass. |
| REQ-TST-02 | Unwanted behaviour | No test SHALL write to the real `state/`, `config.json` or tracked files; tests needing a writable tree SHALL use a `mktemp` clone. |
| REQ-TST-03 | Optional feature | WHERE `--quick` is given, THE suite SHALL skip the fresh-clone end-to-end test. |
| REQ-TST-04 | Ubiquitous | The launcher menu and the `tests` argument SHALL run the suite. |
| REQ-TST-05 | Ubiquitous | The suite SHALL exercise the parsing logic of security-relevant checks (SIP status, XProtect versions, crash reports, launch surfaces) by extracting the real block from `bin/daily-check.sh` and running it on fixture inputs; WHERE an extraction anchor no longer matches, THE test SHALL fail. |
| REQ-TST-06 | Unwanted behaviour | No test SHALL validate a re-implemented copy of a check's logic; the code under test SHALL be the code that ships. |
| REQ-TST-07 | Ubiquitous | The suite SHALL reject spec table rows whose cell count is not exactly ten or whose first cell is not the check ID. |
| REQ-TST-08 | Unwanted behaviour | The fresh-clone test SHALL fail WHERE stage 1 emits the same check ID twice. |
| REQ-TST-09 | Ubiquitous | The suite SHALL lint every tracked Markdown file against the documentation style in AGENTS.md (Google Markdown style guide): single H1, heading spacing, prose ≤ 80 columns, fenced code with a language, no trailing whitespace, real ordered-list numbering. |
| REQ-TST-10 | Unwanted behaviour | No tracked file SHALL contain machine-specific data: account home paths, the machine hostname or account name, private LAN IPs, or references to private repos. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Regression suite
  Scenario: All green
    When bin/run-tests.sh runs
    Then every line starts with PASS or SKIP
    And the summary reads "0 failed"
    And the exit code is 0

  Scenario: A regression is caught
    Given docs/checks.md is edited by hand
    When bin/run-tests.sh runs
    Then T-03 fails
    And the exit code is 1

  Scenario: Quick mode
    When bin/run-tests.sh --quick runs
    Then T-11 is reported as SKIP

  Scenario: Weakened SIP counts as enabled again
    Given bin/daily-check.sh accepts "enabled (Custom Configuration)" as enabled
    When bin/run-tests.sh runs
    Then T-19 fails
    And the exit code is 1

  Scenario: Retired crash reports count as new again
    Given bin/daily-check.sh loses the Retired exclusion
    When bin/run-tests.sh runs
    Then T-21 fails
```

---

## US-12 — History of corrected bugs

**User story:** As a future maintainer (including future me), I want the list of
bugs this project already had and how each was verified fixed, so that I do not
reintroduce them.

**Summary:** `docs/bug-history.md` is an append-only table: date, where,
symptom, root cause, fix, and how the fix was verified. It is linked from the
README and fed by the spec §14 changelog.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-BUG-01 | State-driven | WHILE a bug is fixed in the scripts, launcher or docs, THE fix SHALL be appended to `docs/bug-history.md` in the same change. |
| REQ-BUG-02 | Unwanted behaviour | The bug history SHALL NOT contain machine data, serials, paths of `local/`, or secrets. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Bug history
  Scenario: Every fixed bug is recorded
    When bin/run-tests.sh fails for a fixed bug
    Then docs/bug-history.md already has a row for it
    And the row names the verification
```

---

## US-13 — Open licence for a public repo

**User story:** As the owner publishing this repo, I want a permissive licence
so others can reuse the agent, while machine data stays private by construction.

**Summary:** the repository ships a top-level `LICENSE` file with the MIT text
(Copyright (c) 2026 Miguel Duarte), referenced from the README.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-LIC-01 | Ubiquitous | The repo SHALL contain a `LICENSE` file with the MIT license text. |
| REQ-LIC-02 | Ubiquitous | The README SHALL link to the licence. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Licence
  Scenario: MIT present
    When LICENSE is read
    Then it starts with "MIT License"
    And it names the copyright holder
    When README.md is scanned
    Then it links to LICENSE
```

---

## US-14 — Contributor guide

**User story:** As a contributor, I want one page that tells me how to set up,
add a check, test and release, so that I can improve the agent without breaking
its contracts.

**Summary:** `CONTRIBUTING.md` (modelled on gfreedman/mac_audit's) covers dev
setup, the project structure, the check contract (one spec row + one `emit`),
testing rules, releases and the style guide.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-CON-01 | Ubiquitous | The repo SHALL contain `CONTRIBUTING.md` covering setup, structure, the check contract, testing, releases, style and PRs. |
| REQ-CON-02 | Ubiquitous | The check contract documented SHALL be: one row in `docs/daily-agent.md` §5 plus one `emit` in `bin/daily-check.sh`, with `bin/list-checks.sh` enforcing no drift. |
| REQ-CON-03 | Unwanted behaviour | CONTRIBUTING SHALL state that checks are read-only, unprivileged, never read secrets, and emit `unverified` rather than guess. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Contributing guide
  Scenario: Present and complete
    When CONTRIBUTING.md is read
    Then it has sections for dev setup, project structure, checks, testing, releases, style
    And it links the check contract to docs/daily-agent.md §5 and bin/list-checks.sh
```

---

## US-15 — Scripted, owner-gated releases

**User story:** As the owner, I want one script that runs a release safely —
preflight, proposal, tag, push, GitHub release — but only when I explicitly
approve, so that nothing is ever published by accident.

**Summary:** `bin/release.sh` (modelled on gfreedman/mac_audit's `release.sh`)
with modes `--preflight`, `--propose vX.Y.Z`, `--execute vX.Y.Z [--dry-run]`.
`--execute` is the approval action. Versioning `vMAJOR.MINOR.BUGFIX —
YYYY-MM-DD`; release text is the human-written `## vX.Y.Z — YYYY-MM-DD` section
of `docs/releases.md`; `main` is cut from `dev` at the first release; idempotent
on existing tags/releases.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-REL-01 | Ubiquitous | The release script SHALL run preflight (branch, tools, clean tree, `bash -n`, gitignore coverage, secret scan, valid example config, green tests, tag absent locally and on origin, release entry present) before any mutation. |
| REQ-REL-02 | Optional feature | WHERE `--propose` is given, THE script SHALL print the version, date, release text and exact commands and SHALL NOT modify the repo, push, tag or release. |
| REQ-REL-03 | State-driven | WHILE `--execute` runs, THE script SHALL commit `docs/releases.md`, push `dev`, cut `main` from `dev` if `origin/main` is absent, create annotated tag `vX.Y.Z`, push it, and create the GitHub release titled `vX.Y.Z — YYYY-MM-DD` with the release text as notes. |
| REQ-REL-04 | Optional feature | WHERE `--dry-run` is combined with `--execute`, THE script SHALL run only the read-only phases and print the commands without executing them. |
| REQ-REL-05 | Unwanted behaviour | IF the tag already exists locally or on origin, THEN THE script SHALL refuse to release. |
| REQ-REL-06 | Unwanted behaviour | IF `docs/releases.md` has no `## vX.Y.Z — YYYY-MM-DD` section, THEN THE script SHALL abort instead of auto-generating release notes. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Release script
  Scenario: Preflight is read-only
    When bin/release.sh --preflight runs
    Then it prints PASS/FAIL lines and a verdict
    And git status --porcelain is unchanged afterwards

  Scenario: Proposal changes nothing
    When bin/release.sh --propose v9.9.9 runs
    Then no tag v9.9.9 exists afterwards
    And no push happened

  Scenario: Execute refuses without the release text
    Given docs/releases.md has no "## v9.9.9" section
    When bin/release.sh --execute v9.9.9 runs
    Then it exits non-zero in preflight
    And nothing is pushed or tagged

  Scenario: Dry run
    When bin/release.sh --execute v1.0.0 --dry-run runs
    Then the push/tag/gh commands are printed
    And git ls-remote --tags origin shows no v1.0.0
```

---

## US-16 — One-command setup for the minimum requirements

**User story:** As a new user cloning the repo, I want one script that tells me
what the agent needs, sets up the local files, and proves everything works, so
that I am running in minutes without reading the docs.

**Summary:** `install.sh` checks what a user needs — macOS, `jq`, `python3`
(`git` is a *developer* requirement, added by `--dev`; `gh`, `vibe` and Homebrew
are optional) — creates `local/` and `config.json` from the examples if absent,
`chmod +x` the scripts, and finishes with `bin/run-tests.sh --quick`. `--check`
is read-only; `--install-missing` runs `brew install` for the missing *user*
tools only because the owner passed the flag — the script itself never pipes
curl into bash.

**Requirements (EARS)**

| ID | Type | Requirement |
|---|---|---|
| REQ-INS-01 | Ubiquitous | The installer SHALL verify Darwin, `jq` and `python3` — the tools a *user* needs to run the agent — and SHALL exit 1 listing any still missing. |
| REQ-INS-06 | Optional feature | WHERE `--dev` is given, THE installer SHALL additionally require `git` (needed only to develop the agent). Without `--dev` the absence of `git` SHALL be reported as information, never as a failure. |
| REQ-INS-02 | State-driven | WHILE `local/` or `config.json` are absent, THE installer SHALL create them from `local.example/` / `config.example.json` (unless `--check`). |
| REQ-INS-03 | Optional feature | WHERE `--install-missing` is given AND Homebrew is present, THE installer SHALL `brew install` the missing required tools; otherwise it SHALL print the exact commands for the owner. |
| REQ-INS-04 | Unwanted behaviour | The installer SHALL NOT execute `curl … | bash`; it SHALL print the Homebrew installer command for the owner to run. |
| REQ-INS-05 | Ubiquitous | The installer SHALL end by running the quick regression suite and SHALL report pass/fail counts. |

**Acceptance criteria (Gherkin)**

```gherkin
Feature: Installer
  Scenario: Check mode changes nothing
    When ./install.sh --check runs
    Then the exit code is 0 (all required tools present)
    And git status --porcelain is identical before and after

  Scenario: Setup creates the local files once
    Given no config.json exists
    When ./install.sh runs
    Then config.json exists and is valid JSON
    And a second run reports it already exists

  Scenario: Missing tool is reported, not auto-installed
    Given jq is not on PATH
    When ./install.sh runs
    Then it exits 1 and prints "brew install jq" — without running brew
```
