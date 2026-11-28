# Tests — regression suite

`bin/run-tests.sh` is the automatic regression suite. It is **safe to run anytime**:
every test is either read-only on the real machine or runs in a throwaway copy of the
tree (`mktemp`), so no real `state/`, `reports/` or `config.json` is touched by a test.

```bash
bin/run-tests.sh           # full suite, ~25 s (includes one real stage-1 run in a temp clone)
bin/run-tests.sh --quick   # skip the slow fresh-clone test, ~5 s
./run.command tests        # same, from the menu
```

Exit code: `0` all pass · `1` at least one failure (failing test names are printed) ·
`64` setup/usage error. Run it before every push and after any change to `bin/`,
`run.command`, `docs/daily-agent.md` §5 or `config.example.json`.

## The tests

| ID | What it proves | How |
|---|---|---|
| T-01 | Every shell entry point parses | `bash -n bin/*.sh run.command` |
| T-02 | The spec §5 and `bin/daily-check.sh` emit the same check IDs | `bin/list-checks.sh --check-only` must print "no drift" |
| T-03 | `docs/checks.md` is in sync with the spec | regenerate and `git diff --quiet` |
| T-04 | Launcher CLI contract | non-TTY → 64, `--help` → 0, bogus arg → 64 |
| T-05 | `config.example.json` is valid JSON and self-commenting | `jq -e .` + at least one `_comment` key exists |
| T-06 | Config precedence env > `config.json` > default | temp `MYMAC_CONFIG` file + env var through `bin/effective-config.sh` |
| T-07 | Private paths are gitignored | `git check-ignore` lists all 6 of `local reports logs state config.json .DS_Store` |
| T-08 | No secrets in tracked files | `git grep` for private keys, `op://` vault paths, UUIDs → 0 hits |
| T-09 | The status page exists and the HTML is script-free | `reports/latest.md` + `latest.html` exist, no `<script`, contains the data-not-instructions notice |
| T-10 | Stage-1 JSON schema and counts | newest `checks-*.json`: every row has `id/status/value/expected`, IDs match the ID grammar, status counts add up |
| T-11 | Fresh clone works end to end (slow) | temp copy of the tree: `daily-check.sh` exits ≤3, `status-report.sh` writes `latest.md`+`latest.html`, `--accept` records once and refuses the second time (64) |
| T-12 | Every spec row is complete | `bin/list-checks.sh --check-only` must not report missing `Recommendation` / `Why` / `Links` / `Fix by` (`agent`\|`owner`) cells |
| T-13 | The report JSON is complete and secret-free | `reports/latest.json` has the machine basis + schema keys, counts add up, `machine_key` is a sha256, `raw_serial` is `"redacted"`, no UUID/serial strings |
| T-14 | `install.sh --check` is green and read-only | exit 0 and `git status --porcelain` identical before/after |
| T-15 | `bin/theme.sh` cycles the theme; the HTML has a CSS-only toggle and full-width tables | `theme=dark/light/auto` markers, `id="tt"` + `:has(#tt:checked)` rules, full-width CSS, still zero `<script>`; restores auto |
| T-16 | Attributions + token theming | `ATTRIBUTIONS.md` names shadcn/ui, macAssay, mac_audit, SOFA; latest.html uses `--background`/`--radius` tokens, a dark media query, and shows the health summary once (dashboard only) |

## Adding a test

1. Add a row to the table above (ID, what it proves, how).
2. Add a block in `bin/run-tests.sh` using `ok "T-nn name"` / `bad "T-nn name" "detail"`.
3. Keep the rule: **read-only on the real machine, or a temp clone**. A test that needs
   real state is a manual check, not a test — put it in `docs/daily-agent.md` instead.
4. Run the full suite; commit the doc and the script together.

## Known limits

- T-11 runs stage 1 for real inside the temp clone, so the suite takes ~20 s extra;
  `--quick` skips it for fast iteration.
- The suite does not test stage 2 (the Vibe agent): it spends network and tokens by
  design. Stage 2 is bounded by budgets, not by tests.
- No network-offline test for VUL-01: simulating offline reliably is flaky; the code
  path (unreachable → `unverified`) is covered by review, not by this suite.
