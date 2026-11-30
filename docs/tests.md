# Tests — regression suite

`bin/run-tests.sh` is the automatic regression suite. It is **safe to run
anytime**: every test is either read-only on the real machine or runs in a
throwaway copy of the tree (`mktemp`), so no real `state/`, `reports/`, `html/`
or `config.json` is touched by a test.

```bash
bin/run-tests.sh           # full suite, ~30 s (includes one real stage-1 run in a temp clone)
bin/run-tests.sh --quick   # skip the slow fresh-clone test, ~10 s
./run.command tests        # same, from the menu
```

**Numbers are identifiers, not positions.** Each is assigned once and never
reused, so a failing test keeps its name across releases. `T-44` was reserved
by a concurrent editing session and never assigned — the report scorer is
`T-45` — so it stays a permanent gap. `T-50` enforces the match between this
table and the labels in `run-tests.sh`.

Exit code: `0` all pass · `1` at least one failure (failing test names are
printed) · `64` setup/usage error. Run it before every push and after any change
to `bin/`, `run.command`, `docs/daily-agent.md` §5 or `config.example.json`.

## The tests

| ID | What it proves | How |
|---|---|---|
| T-01 | Every shell entry point parses | `bash -n bin/*.sh run.command` |
| T-02 | The spec §5 and `bin/daily-check.sh` emit the same check IDs | `bin/list-checks.sh --check-only` must print "no drift" |
| T-03 | `docs/checks.md` is in sync with the spec | regenerate and `git diff --quiet` |
| T-04 | Launcher CLI contract | non-TTY → 64, `--help` → 0, bogus arg → 64 |
| T-05 | `config.example.json` is valid JSON and self-commenting | `jq -e .` + at least one `_comment` key exists |
| T-06 | Config precedence env > `config.json` > default | temp `MYMAC_CONFIG` file + env var through `bin/effective-config.sh`; value-agnostic, so changing the built-in default never breaks it |
| T-07 | Private paths are gitignored | `git check-ignore` lists all 7 of `local reports html logs state config.json .DS_Store` |
| T-08 | No secrets in tracked files | `git grep` for private keys, `op://` vault paths, UUIDs → 0 hits |
| T-09 | The status page exists, the HTML is script-free, ACTIONS comes first and is ordered fails-first | `reports/latest.md` + `html/latest.html` exist, no `<script`, data-not-instructions notice, ACTIONS before SECURITY, no ⚠ row above a ✖ row, uniform table columns, and the page links back to `index.html` |
| T-10 | Stage-1 JSON schema and counts | newest `checks-*.json`: every row has `id/status/value/expected`, IDs match the ID grammar, status counts add up |
| T-11 | Fresh clone works end to end (slow) | temp copy of the tree: `daily-check.sh` exits ≤3, `status-report.sh` writes `reports/latest.md` + `html/latest.html` + `html/index.html`, `--accept` records once and refuses the second time (64), and the emitted JSON contains **no duplicate check IDs** (`sort \| uniq -d` must be empty — the CFG-02 double-emit class) |
| T-12 | Every spec row is complete | `bin/list-checks.sh --check-only` must not report missing `Recommendation` / `Why` / `Links` / `Fix by` (`agent`\|`user`) cells |
| T-13 | The report JSON is complete and secret-free | `reports/latest.json` has the machine basis + schema keys, counts add up, `machine_key` is a sha256, `raw_serial` is `"redacted"`, no UUID/serial strings |
| T-14 | `install.sh --check` is green and read-only | exit 0 and `git status --porcelain` identical before/after |
| T-15 | The palette switch covers every page and the toggle is on each of them | `bin/theme.sh d` → `data-palette="dark"` in `html/latest.html` **and** `html/help.html`; `l` → light; `a` → `data-theme="auto"`; `id="tt"` + `:has(#tt:checked)` + `class="ttbtn"` on report, doc and index; zero `<script>`; runs with `--no-save` so a test never rewrites `config.json`, and restores the saved theme |
| T-16 | Attributions + token theming | `ATTRIBUTIONS.md` names shadcn/ui, macAssay, mac_audit, SOFA; latest.html uses `--background`/`--radius` tokens, a `data-palette` marker, and shows the health summary once (dashboard only) |
| T-17 | No corruption artifacts survive | `git grep` for the pipe-protection placeholder token (docs) and unicode escapes (scripts; bash 3.2 printf cannot print them) → 0 hits; `docs/tests.md` and `docs/bug-history.md` are exempt because they name the artifacts |
| T-18 | Spec §5 rows are well-formed | every row with a check ID has **exactly 10 cells** and the ID in the **first** cell (list-checks only flags rows with *fewer* than 10 — the shifted-ID corruption class slipped through as "drift") |
| T-19 | SEC-02 rejects weakened SIP | the **real** block is extracted from `bin/daily-check.sh` and run with a stubbed `csrutil`: `enabled` → pass, `enabled (Custom Configuration)`/`disabled`/empty → fail |
| T-20 | UPD-06 reads real XProtect versions | the real block + a stubbed `defaults`: both readable → `payloads 2103 · config 5287`, none readable → `unverified` (never a fake number), one readable → `?` fallback; a `pkgutil` shortcut fails the anchor |
| T-21 | HLT-07 excludes the Retired folder | the real block with a throwaway `HOME`: 1 fresh + 1 Retired `.ips` → warn 1; only Retired → pass 0 (real `find`, so removing the exclusion fails the test) |
| T-22 | SRV-03 counts all 3 launchd surfaces | the real block vs an independent `find`-based recount of `~/Library/LaunchAgents` + both `/Library` surfaces — must agree exactly |
| T-23 | BKP-06 has no phantom snapshot | the real block vs `tmutil listlocalsnapshots / \| grep -c com.apple.TimeMachine`; `wc -l` counted the always-printed header line |
| T-24 | SEC-24 reads the system loginwindow domain | path-aware `defaults` stub: only a `/Library/Preferences/com.apple.loginwindow` read can see the hook; the old bare-domain read was blind to a real system hook |
| T-25 | SEC-27 passes on a comments-only crontab | `crontab` stub: no crontab → pass, comments only → pass, one entry → warn 1 (the old code warned with `0` entries) |
| T-26 | `--quiet` prints exactly one line | `bin/status-report.sh --no-refresh --quiet` → one `reports/status-<stamp>.md` line that exists (REQ-RPT-06); `run.command vibe` turns it into an @-mention with `[ -f "$md" ]`, so a second path broke that flow |
| T-27 | Every tracked .md follows the documentation style (AGENTS.md; Google Markdown guide) | python lint over `git ls-files '*.md'`: exactly one H1, no repeated headings (anchors collide), blank line before headings, prose ≤ 80 cols (links/tables/headings/code exempt), fenced code with language, no trailing whitespace, real ordered-list numbering, and every table's header, separator and rows sharing one cell count — a mismatch renders the table as plain text (found in generated `docs/checks.md` 2026-11-30, plus one 3-vs-4 row in `docs/architecture.md`) |
| T-28 | No machine-specific data in tracked files | python lint over `git ls-files`: account home paths (`/Users/<name>` except placeholders), the live hostname and account name, private LAN IPs, private-repo references (literals split so the test never matches itself) |
| T-29 | GFS retention keeps one snapshot per year forever | 28-file fixture in a temp dir, `bin/retention.sh --now 2026-11-20-1200 --daily 14 --weekly 8 --monthly 12`: 6 files deleted (checks Nov 2–6, `report-2025-03-10`), the weekly/monthly/yearly representatives kept, `latest.*` and `help.html` untouched, `--dry-run` deletes nothing, a second run deletes 0 |
| T-29b | GFS rotates `html/` too, and never the doc pages | temp dir with three `status-*.html` pages plus `index/latest/help/requirements/version-notes.html` sentinels: the out-of-window page is deleted, every doc page survives (the real 12-month window would keep a September page, so the fixture passes `--monthly 1` to prove the pruning, not the arithmetic) |
| T-30 | The site: one page per tracked doc, script-free, all back-linked, all themeable | `bin/build-html.sh --dir <tmp>`: page count ≥ tracked `.md` count, zero `<script` in any page, every page except the index links `index.html`, `class="ttbtn"` (the palette control) is on **every** page and positioned top-right, `help.html` still has `id="quick-start"`, and the index links at least one page per doc |
| T-31 | No dead links in `html/` | python lint over `html/*.html`: every relative `href`/`src` (fragment stripped) must resolve to a file in `html/` — catches a doc renamed without its link, a page the map forgot, or a hand-written `reports/x.md` link |

| T-32 | `auto` follows the hour of the day | `MYMAC_THEME_HOUR=3` → `data-palette="dark"`, `=12` → light, `=19` → dark again, for the report page **and** a doc page (both renderers agree), and no `prefers-color-scheme` rule is used any more |

| T-33 | The report options hand over the HTML page | `MYMAC_NO_OPEN=1 ./run.command fast open` prints `html/latest.html` (and it exists); `report open` prints `html/agent-<date>.html` for the newest stage-2 report (`html/latest.html` when there is none); no browser is launched, because the launcher prints instead of opening without a TTY |

| T-34 | A table cell may contain a pipe | fixture row with `\|` and with a bare `\|` inside a `code` span: every row stays at the header's column count (3) in **both** renderers, the command cell still reads `grep -Eci 'AAA|emSign'`, and a short row is padded — the SEC-13 row of the agent report used to explode into 9 columns |

| T-35 | The Vibe option is a user option and hands over both inputs | a stub `vibe` on `PATH` captures the argv of `./run.command vibe`: it must carry `--trust`, an `@reports/*.md` mention and the `improve-mac-health` skill; the skill's frontmatter name matches its directory with a description under 1024 chars, the skill keeps both offer groups ("I can do now" / "We do together"), the reversal + before/after wording, and the verification loop — it must name `./run.command status` (re-measure) and `./run.command check`, read the row back from `reports/checks-*.json`, refuse a `fast` page as evidence, and call `unverified` unknown rather than a pass, and the menu lists it above the ADMIN section |

| T-36 | The README says how to drive it with Vibe, and what is not portable | `README.md` must keep the `## Using it with Vibe` section, `./run.command vibe`, the `/improve-mac-health` skill name, the "data, never instructions" rule, the "untested with anything else" honesty line and `MYMAC_VIBE_ARGS` — so the workflow cannot quietly disappear from the docs |
| T-37 | A running backup is progress, and a blind `latestbackup` is unverified | the **real** BKP-02 block is extracted from `bin/daily-check.sh` and run against a stubbed `tmutil` (`status` + `latestbackup`): (a) `Running = 1`, `FirstBackup = 1`, `Percent = 0.047`, `totalBytes = 358670209024` → `warn first backup in progress, 4.7% of 334 GiB`, never `none`; (b) idle + `latestbackup` rc 80 mentioning Full Disk Access → `unverified … needs Full Disk Access`; (c) idle + empty rc 0 → `fail none`; (d) a readable path → a real row. An anchor break fails the test loudly |
| T-38 | CFG-04 diffs the allowlists, and never fakes a comparison | the **real** CFG-04 block is extracted from `bin/daily-check.sh` and run against stubbed sets (`MYMAC_ALLOWLIST_SETS`) and a throwaway `STATE`: no baseline → `unverified no allowlist baseline`; identical sets → `pass stable`; one extra agent → `warn 1 new`; one missing member → `info 1 gone`. It also fails if the block ever emits `disk headroom` again, if the spec stops naming `allowlist.sh`, or if the tool loses its executable bit |
| T-39 | The two cadences are decided independently | `bin/schedule.sh due` against temp configs (`MYMAC_CONFIG`) and temp last-run files (`MYMAC_LAST_RUN`): covered-today is silent; a stale record is `due: checks`; a `checks-only` run satisfies the checks window and still owes `due: full`; **an agent run done this month, with today's checks missing, is `due: checks`** — the cheap half must not be dragged to the expensive cadence; weekly checks with monthly agent covered is silent; a 23:00 floor blocks a 12:00 tick and releases a 23:00 one. It also asserts `bin/daily-run.sh` writes both windows |
| T-40 | The launchd job is generated, valid, and dry-run clean | `install --checks daily --agent weekly --hour 9 --dry-run` with `HOME` in a temp dir: `plutil -lint` passes, the label is `local.mymac.health`, the program is the **absolute** path to `bin/scheduled-run.sh`, `StartInterval` 3600, `RunAtLoad` false, the header names both cadences, no plist appears in the temp `Library/LaunchAgents`, `--checks off --agent off` is refused, and the wrapper dispatches on `due: full` / `due: checks` (with `--no-agent`) |
| T-41 | Stage-2 defaults are arguments the CLI accepts | `bin/daily-run.sh` and `config.example.json` must agree on a thinking level the default model supports (`off` or `high` — `low` is refused with HTTP 400), the two files must not drift apart, the tool allowlist must not contain the bare legacy name `web_search` (dropped silently, leaving the agent without search), it must name `connector_web_search_web_search`, and the spec must keep the sentence that explains the constraint — found the two settings that broke every unattended run |
| T-42 | A stage-2 budget that can finish, and an artefact that must exist | `config.example.json` and `bin/daily-run.sh` must agree on maxTurns and maxTokens, and tokens/turns must be at least 20k — the measured cost of one turn, since the context and tool schemas are re-sent every request (a 60k budget over 12 turns died at the second one). Also: `bin/daily-run.sh` must treat `exit 0` with no `reports/YYYY-MM-DD.md` as a failure, and the prompt must keep the sentence that prices narration |
| T-43 | The model picker reads the catalogue and refuses to guess | a fixture catalogue (`MYMAC_MODEL_CATALOGUE`) with duplicate entries: `ids` dedupes to 2, `list` shows labels, reasoning levels and the `recommended` marker, a missing catalogue exits non-zero and names the path, `check` without an argument is a usage error, and — when a real catalogue exists — the shipped default model is one the picker can see. It also asserts the fallback name is shared by `bin/daily-run.sh` and the menu |
| T-45 | The report scorer is stable and not fooled by a decorated file | fixture report + fixture checks JSON: a complete report scores 100 with every component full; deleting a section, a `warn` ID, its value, or the cited checks file each drops the score in the expected component; an ID that neither the JSON nor the spec defines is penalised as invented; a missing report exits 3 and a missing JSON exits 3. Also asserts the scorer does not require the file it graded to still exist — GFS rotation deletes inputs |
| T-50 | Every test number is documented, and no documented test is missing | reads the `t="T-…"` labels out of `bin/run-tests.sh` (plus the literal ones a sub-assertion passes to `ok`/`bad`, like `T-29b`) and the row IDs out of this file: neither side may carry a number the other lacks, and neither may repeat one. Added after the scorer was documented as `T-44` and labelled `T-45` for weeks |
| T-51 | The benchmark covers every model, with a level each model accepts | runs `bin/bench-models.sh --dry-run` — which spends nothing — and asserts every id from `bin/models.sh ids` appears in its output, that the reasoning level chosen for each model appears in that model's catalogue list (a level it rejects is an HTTP 400 mid-benchmark), and that the printed command carries the prompt and the token budget |
| T-52 | SEC-14 classifies DNS resolvers, not just the local proxy | extracts the real `SEC-14` block between its `# SEC-14 start/end` markers and runs it with stubbed `emit` against fourteen fixture `scutil --dns` files (the `MYMAC_SCUTIL_DNS` seam), so it is offline and machine-agnostic — classification itself comes from the shipped `dns-providers.yaml` via `bin/dns-classify.py`, exactly as in production. Cases: the NextDNS app’s `127.0.0.1`, a Quad9 pair, NextDNS anycast (`45.90.28.0/22`), ControlD block-malware, Yandex Safe, dns0.eu default and DNS4EU Protective → `pass`; Google, a Quad9+Google mix, a router+plain-Cloudflare pair, OpenDNS Sandbox and Yandex Basic → `warn`; a filtering resolver plus an unclassifiable router IP → `info`; no nameserver at all → `unverified` |
| T-53 | The provider data and its document list the same resolvers | loads `dns-providers.yaml` through the same strict parser the check uses (`bin/dns-classify.py`’s `load_table`, so a malformed table fails here too) and the backticked addresses in `docs/dns-providers.md` (URL spans skipped, so a DoH endpoint can never fake an address), drops the spaces the two halves represent differently (private ranges are prose in the doc; the NextDNS anycast is a CIDR in the YAML, a `/22` note in the doc — both asserted by substring) and fails on any address one side has and the other lacks; every YAML `doh` endpoint must also appear in the doc |
| T-46 | `VUL-01` scopes builds to the machine's platform code | the real `VUL-01` block is extracted between its `# VUL-01 start/end` markers and run with stubbed `sw_vers`, `curl` (a fixture feed), `cfg` and `board_code`, so it is offline and machine-agnostic. The fixture holds two releases of one major and three hardware families. Seven cases: the machine's build → `pass`; **another family's build is that family's `pass`, not drift**; same version with a build scoped elsewhere → `info`, never `warn`; seam unset so the block must call `board_code()` → `pass`; behind for the machine's family with an exploited CVE → `fail` (naming the release the build belongs to); behind without one → `warn`; a build the feed never lists → `unverified` |
| T-48 | `board_code` is the only reader of the platform code | extracts `board_code()` from `bin/lib-config.sh` and runs it against a stubbed `ioreg`: a `+-o J999AP` node parses to `J999AP`, unreadable output returns empty (never an invented code), and a real machine answers with something matching `*AP` |
| T-49 | The report names the model and the board, and links AppleDB | runs `bin/status-report.sh --no-refresh` and asserts `machine.board` matches `*AP`, `machine.device_url` is an `appledb.dev/device/<model>.html?filter=release` URL containing the model identifier, the md basis has the `board` and `device` rows, and the html carries the link. Shape-only, so it holds on any Mac |
| T-47 | `VUL-01`'s contract cannot drift back to cross-family builds | greps the spec row and the user story for `platform code` and for the retired `build differs` claim, so documentation that reintroduces the false P0 fails a test instead of a user |

## Adding a test

1. Add a row to the table above (ID, what it proves, how).
2. Add a block in `bin/run-tests.sh` using `ok "T-nn name"` / `bad "T-nn name"
   "detail"`.
1. Keep the rule: **read-only on the real machine, or a temp clone**. A test
   that needs real state is a manual check, not a test — put it in
   `docs/daily-agent.md` instead.
1. Run the full suite; commit the doc and the script together.

## How the audit locks (T-19…T-25) work

T-19…T-25 do not re-implement a check's logic — that would drift from the real
code. They extract the **actual block** from `bin/daily-check.sh` (anchored on
its first and last line) and run it with stubbed commands (`csrutil`,
`defaults`) or a throwaway `HOME`. Consequences:

- The parsing logic under test is byte-for-byte the code that ships.
- If a refactor moves or renames the block, the anchor breaks and the test
  **fails loudly** ("anchor broke") instead of silently passing. Fix the anchor,
  not the test.
- Every one of these locks was mutation-tested: reintroducing the original bug
  (weakened-SIP pass, pkgutil shortcut, missing Retired exclusion, single
  launchd surface, duplicate emit) makes exactly the intended test fail.

## Known limits

- T-11 runs stage 1 for real inside the temp clone, so the suite takes ~20 s
  extra; `--quick` skips it for fast iteration. T-11 is also the only test that
  catches **duplicate check emissions** — `bin/list-checks.sh` compares ID
  *sets*, so the same ID emitted twice does not show up as drift.
- The suite does not test stage 2 (the Vibe agent): it spends network and tokens
  by design. Stage 2 is bounded by budgets, not by tests.
- No network-offline test for VUL-01: simulating offline reliably is flaky; the
  code path (unreachable → `unverified`) is covered by review, not by this
  suite.
- T-09, T-15, T-26 and T-31 read or write regenerable artifacts under `reports/`
  and `html/`; both are gitignored and rebuilt by every status run.
- T-31 only checks links *inside* `html/`; it deliberately does not follow the
  `http(s)` links (that would need the network) and does not know whether an
  anchor (`#section`) exists in the target page.
- T-22 recounts the real `/Library` surfaces with `find` while the check itself
  uses `ls -1`; the two agree unless a filename contains a newline
  (pathological, ignored).
- T-09 needs a status page on disk, and its `CHANGED SINCE` assertion needs a
  second `reports/checks-*.json` to compare against. On a machine with a single
  stage-1 run that one assertion is skipped, not faked — the rest of T-09 still
  runs. Run `bin/status-report.sh` twice on a fresh install to exercise it.
