# Bug History — every bug found in this project and how it was fixed

Append-only. Newest last. Each row: what was wrong, how it showed up, the fix,
and how the fix was verified. Sources: `docs/daily-agent.md` §14 changelog, the
session commits, and `local/maintenance-log.md` (private). This file contains no
machine data.

| Date | Where | Symptom | Root cause | Fix | Verified by |
|---|---|---|---|---|---|
| 2026-11-28 | SEC-13 (stage 1) | Distrusted root CAs counted as 4, real number was 2 | `openssl -print_certs` lists each root as subject **and** issuer; the grep counted both | count `^subject=` lines only | live run: 2 → matches manual count |
| 2026-11-28 | SEC-06 (stage 1) | Script would not even start | bash 3.2 cannot parse `case` inside `$( … )` | rewrote the pipeline with `[[ … ]]` | `bash -n` + live run |
| 2026-11-28 | HLT-01 (stage 1) | Disk at 13.0% free reported as pass (≥15%) | `df -h` rounds; 13.0% can round up past the threshold | compute from `df -k` raw blocks | live run: exact percentage |
| 2026-11-28 | HLT-08 (stage 1) | Load check never warned | warn condition was inverted | warn when 1-min load > 2× cores | live run under load |
| 2026-11-28 | SRV-03 (stage 1) | Launch-agent count 10 vs real 8 | word-splitting broke on filenames with spaces | `ls -1 … \| wc -l` | live run: 8 = 8 |
| 2026-11-28 | CFG-02 (stage 1) | 42 rows but 41 unique IDs | the same check was emitted twice | deduplicated | T-10 schema test (counts add up) |
| 2026-11-28 | VUL-01 / SOFA | Offline and malformed feed looked identical | one error path for both | distinguish unreachable vs invalid JSON; both → `unverified` | code review + live run |
| 2026-11-28 | SEC-31 (stage 1) | 2 "debug ports" reported on a quiet machine | `grep` matched its own command line in `ps` output | `grep -v grep` | live run: 0 |
| 2026-11-28 | SEC-17 (stage 1) | Screen-lock check always `unverified` | `sysadminctl -screenLock status` prints the delay to **stderr** on this macOS build; it was discarded with `2>/dev/null` | capture `2>&1` | live run: pass, 300 s |
| 2026-11-28 | UPD-07 (stage 1) | "1 third-party tap" when 4 were installed | `grep -c .` counts lines; the tap list was one line | `wc -w` | live run: 4 |
| 2026-11-28 | run.command | A informational note went to stdout, corrupting scripted output | note printed on stdout | moved to stderr | `./run.command status \| jq` style pipelines |
| 2026-11-28 | bin/list-checks.sh | Generated `docs/checks.md` had mangled em-dashes and broken code spans; `cut` aborted with "Illegal byte sequence" | byte-oriented awk/sed/BSD `cut` under a non-UTF-8 locale | parser rewritten in python3; `LC_ALL=C.UTF-8` pinned | `bin/run-tests.sh` T-02/T-03 |
| 2026-11-28 | bin/run-tests.sh T-11 | Fresh-clone test failed: `report-html.sh` missing in the clone | `git archive HEAD` skips not-yet-committed files | clone built from `git ls-files -co --exclude-standard` instead | T-11 passes |
| 2026-11-28 | environment (not our code) | `log show …` failed with "too many arguments"; `timeout` not found; `$UID` empty in fish | zsh builtin shadowing, no coreutils, fish | always `/usr/bin/log`, bound output with `head`, use `(id -u)` | AGENTS.md shell gotchas |
| 2026-11-28 | environment (not our code) | `python3` silently became 3.15.2 after a brew pass | a dependency can steal a bare command name | pin explicit paths when a script depends on a version | AGENTS.md software baseline |

| 2026-11-28 | report tables (md) | HLT-08 row had one extra column | the recommendation contained an escaped pipe; the LABELS parser restored it to a bare `|` and the rows() gsub pattern matched empty everywhere instead of a pipe | LABELS now keeps `\|` escaped; rows() escapes bare pipes only in JSON-sourced cells with `/[|]/` | T-09 asserts uniform column counts per table |
| 2026-11-28 | report (md) | "CHANGED SINCE 2026-11-28-2118" raw stamp | filename used as-is | sed renders `2026-11-28 21:18` | T-09 greps the readable format |
| 2026-11-28 | report (html) | "TOTAL · 10/63" became a bogus section | section detector stripped indentation before matching ALL-CAPS | only unindented lines can be sections | id list |
| 2026-11-28 | report (md) | SERVICES & CONFIGURATION table empty when all pass | zero rows → header only | fallback row "all matching checks pass" | live run |
| 2026-11-28 | report (html header) | date/health/generation repeated in header + notice + footer | three copies of the same facts | md drops the redundant pointer line; HTML renders a dashboard (score circle + count chips) and a one-line notice; footer keeps the generation line | live run |
| 2026-11-28 | report (md) | actions buried at the bottom | ACTIONS was the last block | ACTIONS moved right below MACHINE BASIS, retitled "what needs changing now" | T-09 asserts ACTIONS precedes SECURITY |

| 2026-11-28 | report (html) | Links column cramped ('how-to · source' wrapped mid-word); page did not use full width | body max-width 72em, no nowrap on link/status cells | max-width 160em, nowrap on status/ID/fix-by/links, min-width on the Links column; light/dark/auto theme via bin/theme.sh (re-render, no JS) | visual + T-15 |

| 2026-11-28 | report (html) | HLT-08 recommendation still split into two cells in the HTML | the html table splitter split on `\|` because it did not protect the escape before splitting | `\|` is @P@-protected before the split, restored after | visual: one cell, `ps -Ao %cpu,comm -r \| head` |
| 2026-11-28 | report (md) | empty section showed a stretched 9-column fallback row | fallback row filled every cell with `—` | empty sections now print one line: "✓ all matching checks pass — nothing to report here"; the table header is only printed when rows exist | live run |
| 2026-11-28 | report (md/html) | "HARDENING CHECKLIST — local/..." unclear what the numbers mean | plain text lines `Phase · 10/13` under a file-path title | section retitled "owner progress in …" and rendered as a Phase/Progress table with a TOTAL row | live run |

## Rule that came out of this list

| 2026-11-28 | tests | duplicate check emissions (CFG-02 class) were invisible to the suite — `list-checks.sh` compares ID **sets**, so emitting the same ID twice does not show up as drift | fresh-clone test now runs `jq … | sort \| uniq -d` over the emitted JSON and fails on any duplicate | T-11 (mutation-tested: a re-added `emit SRV-02` duplicate makes it fail with rc7=0) |
| 2026-11-28 | tests | a spec row corrupted into 11 cells with an empty first cell was only caught as vague "drift" — `list-checks.sh` flags rows with **fewer** than 10 cells, never more | T-18 validates the exact shape: exactly 10 cells and the ID in the first cell | T-18 (mutation-tested: re-adding the mangled row fails with the row number) |

| 2026-11-28 | BKP-06 | reported one local snapshot when the machine had none | `tmutil listlocalsnapshots / \| wc -l` counted the always-printed "Snapshots for disk /:" header | count `com.apple.TimeMachine` lines with `grep -c` | T-23 (mutation-tested: `wc -l` again fails with script=1 recount=0) |
| 2026-11-28 | SEC-24 | a real system login hook would never be seen | `defaults read com.apple.loginwindow LoginHook` reads the USER domain; the key lives in `/Library/Preferences`; the printed remediation command had the same flaw | read and delete via the explicit `/Library/Preferences/...` path | T-24 (mutation-tested: the user-domain read returns "pass" with a hook present) |
| 2026-11-28 | SEC-27 | comments-only crontab reported as a warning with 0 entries | `crontab -l` succeeded, so every successful read warned, regardless of entry count | warn only when `n_cr > 0`, pass with "no active entries" otherwise | T-25 (mutation-tested: old branch shows `warn\|0` for a comments-only crontab) |
| 2026-11-28 | BKP-02 | the check could vanish from the report entirely | when `tmutil latestbackup` returned a path without a timestamp the branch emitted nothing | emit `unverified` with the reason instead of silence | final audit; the T-01…T-25 suite keeps it visible |
| 2026-11-28 | SEC-09 | the listener regex carried a dead alternative | `0\.0\.0\.0:\[` can never match — lsof prints `*:port` for both v4 and v6 wildcards | single pattern `(\*\|0\.0\.0\.0\|\[::\]):` | both patterns count 6 on this machine — dead code removed, no behaviour change (verified, not assumed) |
| 2026-11-28 | status report | ACTIONS claimed "critical first" but listed rows in check-ID order; its "State (observed)" column printed the remediation detail, duplicating Recommendation (e.g. SEC-05 showed a `sudo` command as its state) | no sort in the jq, and the awk read `$3 = .detail` | `sort_by(fail first)` + State = observed `.value`; the detail is appended only for count-valued checks (e.g. SEC-06 "21 — orphaned: …") | T-09 now asserts fail rows precede warn rows (mutation-tested by reordering latest.md) |
| 2026-11-28 | status report | the orphaned-rule path list never reached the report | `rows()` printed value/expected but dropped the `.detail` field where the paths live | count values now carry their detail ("21 — orphaned: …") | regenerated report inspected (SEC-06 row) |
| 2026-11-28 | tests | five test defects found by the final audit: T-06 hardcoded `mistral-medium-3.5` (a default change would fail it); T-12 grepped `cells, expected 8` while the message says 10; T-03 created an unused temp file and ignored the generator's exit code; T-15 always restored theme=auto, discarding a forced theme; the new T-09 ordering assertion was inverted | assertions coupled to values/messages instead of behaviour | value-agnostic default check, `cells, expected` prefix, rc checked, original theme restored, ordering logic fixed | full suite green (25 tests) plus one mutation per lock |

| 2026-11-28 | run.command / status-report | "open Vibe primed with the report" always failed with "ERROR: could not generate the status report" | `status-report.sh --quiet` printed the .md **and** .html paths on one line (violating REQ-RPT-06), so `md=$(…)` held two words and `[ -f "$md" ]` was false | `--quiet` prints only the .md path; `run_vibe` also takes `${md%% *}` defensively | T-26 (quiet contract) + `run.command vibe` exercised with a stub `vibe` binary: state line printed, @-mention received as one token |
| 2026-11-28 | docs | tracked .md files violated the project style: multiple H1s, ragged >80-col prose, bare code fences, lazy `1.` list numbering; no rule existed in AGENTS.md | style was never codified, and nothing checked it | AGENTS.md gained a Documentation style section (Google Markdown guide + Why/What/How for human docs); all 16 .md files reflowed to comply; T-27 lints them on every run; list-checks.sh emits compliant checks.md | T-27, mutation-tested (extra H1 / long line / trailing space each fail the lint). The first T-27 draft read its file list from a heredoc that stole python's stdin and passed vacuously — fixed by piping the list into a temp program file |
Every fix above was found by **running the thing**, not by reading it. The
regression suite (`docs/tests.md`) exists so each of these stays fixed: if a fix
regresses, a test fails, not a user.
