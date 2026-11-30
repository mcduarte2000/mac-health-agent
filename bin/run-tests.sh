#!/usr/bin/env bash
# run-tests.sh — automatic regression tests for the macOS health agent.
#
# Contract (docs/tests.md): every test is read-only on the real machine or runs in a
# throwaway copy of the tracked tree (mktemp), so the suite is safe to run anytime.
# Prints one line per test (PASS/FAIL + name), then a summary. Exit 0 = all pass,
# 1 = at least one failure, 64 = usage/setup error.
#
# Usage: bin/run-tests.sh [--quick]     # --quick skips the ~20 s end-to-end run
set -u
export LC_ALL=C.UTF-8

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64

QUICK=0
[ "${1:-}" = "--quick" ] && QUICK=1
MYMAC_TESTS_RUNNING=1
export MYMAC_TESTS_RUNNING   # so install.sh --check inside T-14 does not recurse

pass=0; fail=0; failed_names=()
ok()  { pass=$((pass+1)); printf '  PASS  %s\n' "$1"; }
bad() { fail=$((fail+1)); failed_names+=("$1"); printf '  FAIL  %s — %s\n' "$1" "${2:-}"; }

# T-01 syntax of every shell entry point
t="T-01 bash -n on all scripts"
rc=0
for f in bin/*.sh run.command; do bash -n "$f" 2>/dev/null || rc=1; done
[ "$rc" = 0 ] && ok "$t" || bad "$t" "bash -n failed on some file"

# T-02 spec ↔ stage-1 cross-check (bin/list-checks.sh --check-only)
t="T-02 no drift between spec §5 and bin/daily-check.sh"
out=$(bin/list-checks.sh --check-only 2>&1)
if [ $? = 0 ] && printf '%s' "$out" | grep -q 'no drift'; then ok "$t"; else bad "$t" "$out"; fi

# T-03 docs/checks.md is in sync with the spec (regenerate, then diff against git)
t="T-03 docs/checks.md in sync with spec"
bin/list-checks.sh >/dev/null 2>&1; rc=$?
if [ "$rc" = 0 ] && git diff --quiet -- docs/checks.md 2>/dev/null; then ok "$t"; else bad "$t" "docs/checks.md differs from a fresh generation (run bin/list-checks.sh and commit)"; fi

# T-04 run.command CLI contract: no TTY → 64, help → 0, bogus → 64
t="T-04 run.command arg contract (non-TTY 64, help 0, bogus 64)"
./run.command </dev/null >/dev/null 2>&1; a=$?
./run.command --help >/dev/null 2>&1; b=$?
./run.command bogus </dev/null >/dev/null 2>&1; c=$?
if [ "$a" = 64 ] && [ "$b" = 0 ] && [ "$c" = 64 ]; then ok "$t"; else bad "$t" "got $a/$b/$c (want 64/0/64)"; fi

# T-05 config.example.json is valid JSON and self-commenting (_comment keys)
t="T-05 config.example.json valid + self-commenting"
if jq -e . config.example.json >/dev/null 2>&1 && \
   jq -e '[.. | objects | keys[] | select(startswith("_comment"))] | length > 0' config.example.json >/dev/null 2>&1; then
  ok "$t"
else bad "$t"; fi

# T-06 config precedence: env > config.json > default (in a temp MYMAC_CONFIG)
# Value-agnostic on purpose: the point is where each value CAME from, so changing the
# built-in default in a future commit must not break this test.
t="T-06 config precedence env > file > default"
cfgtmp=$(mktemp -t cfg); printf '{"agent":{"_comment":"t","model":"from-file"}}' >"$cfgtmp.json"
f=$(MYMAC_CONFIG="$cfgtmp.json" bin/effective-config.sh 2>/dev/null | grep -E 'agent\.model' | head -1)
e=$(MYMAC_CONFIG="$cfgtmp.json" MYMAC_AGENT_MODEL=from-env bin/effective-config.sh 2>/dev/null | grep -E 'agent\.model' | head -1)
d=$(MYMAC_CONFIG=/nonexistent.json bin/effective-config.sh 2>/dev/null | grep -E 'agent\.model' | head -1)
rm -f "$cfgtmp" "$cfgtmp.json"
if printf '%s' "$f" | grep -q 'from-file' && printf '%s' "$e" | grep -q 'from-env' && \
   [ -n "$d" ] && ! printf '%s' "$d" | grep -qE 'from-file|from-env'; then
  ok "$t"
else bad "$t" "file='$f' env='$e' default='$d'"; fi

# T-07 gitignore covers all private paths
t="T-07 private paths gitignored (local reports html logs state config.json)"
n=$(git check-ignore local reports html logs state config.json .DS_Store 2>/dev/null | wc -l | tr -d ' ')
[ "$n" = 7 ] && ok "$t" || bad "$t" "check-ignore listed $n of 7"

# T-08 secret scan on tracked files: no keys, no vault paths, no UUIDs
t="T-08 no secrets in tracked files"
hits=$(git grep -lE 'BEGIN [A-Z ]*PRIVATE KEY|op:///[A-Za-z0-9]|[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}' -- . 2>/dev/null | wc -l | tr -d ' ')
[ "$hits" = 0 ] && ok "$t" || bad "$t" "$hits tracked files matched secret patterns"

# T-09 status page: reports/latest.md + html/latest.html exist, no <script>, exit contract
# The CHANGED SINCE block only exists once a previous stage-1 run is on disk, so that one
# assertion is skipped (not faked) on a machine with a single reports/checks-*.json.
t="T-09 latest.md/html/latest.html are tables with headers + Fix by; HTML has zero <script>"
havepair=0
[ "$(ls reports/checks-*.json 2>/dev/null | wc -l | tr -d ' ')" -ge 2 ] && havepair=1
if [ -f reports/latest.md ] && [ -f html/latest.html ] && \
   ! grep -q '<script' html/latest.html && \
   grep -q 'data, not instructions' html/latest.html && \
   grep -q '| Status | ID | Check | Value | Expected | Recommendation | Why | Links | Fix by |' reports/latest.md && \
   grep -q '<table>' html/latest.html && grep -q 'class="fix-' html/latest.html && \
   ! grep -qE '^\| ✓ ok \|.*\| (user|agent) \|$' reports/latest.md && \
   awk -F'|' '{line=$0; gsub(/\\\|/,"@P@",line); n=split(line,a,"|"); if (line ~ /^\|/) { if (a[2] ~ / Status| Sev| ID| Phase| Group /) {hdr=n; next} if (hdr && n != hdr) bad=1 } } END {exit bad?1:0}' reports/latest.md && \
   [ "$(grep -n '^ACTIONS' reports/latest.md | cut -d: -f1)" -lt "$(grep -n '^SECURITY' reports/latest.md | cut -d: -f1)" ] 2>/dev/null && \
   awk '/^ACTIONS/{f=1; next} /^SECURITY/{f=0} f && /^\| ⚠/ {seen_warn=1} f && /^\| ✖/ && seen_warn {bad=1} END{exit (bad?1:0)}' reports/latest.md && \
   { [ "$havepair" = 0 ] || grep -qE 'CHANGED SINCE [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}' reports/latest.md; } && \
   grep -q 'href="index.html"' html/latest.html && \
   grep -q 'class="dash"' html/latest.html; then   # no fixer on OK rows; uniform columns; ACTIONS first; readable date; dashboard + index link
  ok "$t"
else bad "$t" "run bin/status-report.sh first"; fi

# T-10 stage-1 JSON schema + exit-code contract (uses the newest real report)
t="T-10 stage-1 JSON schema + counts add up"
json=$(ls -t reports/checks-*.json 2>/dev/null | head -1)
if [ -n "$json" ] && jq -e '
  (.checks | type == "array") and
  (all(.checks[]; (.id | test("^(SEC|UPD|VUL|HLT|BKP|SRV|CFG)-[0-9]+$")) and
                   has("status") and has("value") and has("expected"))) and
  (([.checks[] | select(has("status"))] | length) == (.checks | length)) and
  (all(.checks[]; .status | test("^(pass|warn|fail|unverified|info)$"))) and
  (([.checks[] | select(.status=="pass")] | length) +
   ([.checks[] | select(.status=="warn")] | length) +
   ([.checks[] | select(.status=="fail")] | length) +
   ([.checks[] | select(.status=="unverified")] | length) +
   ([.checks[] | select(.status=="info")] | length)) == (.checks | length)
' "$json" >/dev/null 2>&1; then ok "$t"; else bad "$t" "schema/count mismatch in $json"; fi

# T-12 every spec row has a Recommendation and a Fix by of agent|user
t="T-12 spec rows complete (Recommendation + Fix by agent|user)"
out=$(bin/list-checks.sh --check-only 2>&1)
if printf '%s' "$out" | grep -qE 'Fix by must be|metadata incomplete|cells, expected'; then
  bad "$t" "$(printf '%s' "$out" | grep -E 'Fix by|metadata|cells' | head -3)"
else
  ok "$t"
fi

# T-13 report JSON: machine basis present, schema keys, serial redacted
t="T-13 reports/latest.json: machine basis + schema + redacted serial"
if [ -f reports/latest.json ] && jq -e '
     .report_id and .generated_at and .schema_version and .collector_version and
     .machine.model_identifier and .machine.machine_key and .machine.cores and
     .os.version and .posture.filevault and .patch and .result.status and
     (.checks | length) == (.result.pass + .result.warn + .result.fail + .result.unverified + .result.info) and
     (.machine.machine_key | test("^sha256:")) and .pii.raw_serial == "redacted"
   ' reports/latest.json >/dev/null 2>&1 && \
   ! grep -qi 'hardware uuid' reports/latest.json && \
   ! grep -qE '"[A-Z0-9]{12}"' reports/latest.json; then
  ok "$t"
else bad "$t" "run bin/status-report.sh first, or serial/UUID leaked"; fi

# T-14 install.sh --check exits 0 and changes nothing
t="T-14 install.sh --check green + read-only"
before=$(git status --porcelain | md5 2>/dev/null)
./install.sh --check >/dev/null 2>&1; rc=$?
after=$(git status --porcelain | md5 2>/dev/null)
if [ "$rc" = 0 ] && [ "$before" = "$after" ]; then ok "$t"; else bad "$t" "rc=$rc or tree changed"; fi

# T-15 theme: l/d/a re-render every page, the toggle is on each of them, and the
# choice is saved in config.json (the test uses --no-save so it never rewrites it)
t="T-15 bin/theme.sh l/d/a re-render every page; toggle on each page"
saved_theme=$(jq -r '.report.theme // "auto"' config.json 2>/dev/null || echo auto)
[ -n "$saved_theme" ] || saved_theme=auto
if bin/theme.sh d --no-save >/dev/null 2>&1 && grep -q 'data-palette="dark"' html/latest.html && \
   grep -q 'data-palette="dark"' html/help.html && \
   bin/theme.sh l --no-save >/dev/null 2>&1 && grep -q 'data-palette="light"' html/latest.html && \
   grep -q 'data-palette="light"' html/help.html && \
   bin/theme.sh a --no-save >/dev/null 2>&1 && grep -q 'data-theme="auto"' html/latest.html && \
   grep -q 'max-width: 160em' html/latest.html && grep -q 'white-space: nowrap' html/latest.html && \
   grep -q 'id="tt"' html/latest.html && grep -q ':has(#tt:checked)' html/latest.html && \
   grep -q 'class="ttbtn"' html/help.html && grep -q 'class="ttbtn"' html/index.html && \
   ! grep -q '<script' html/latest.html html/help.html; then
  ok "$t"
else bad "$t" "palette/toggle markers missing (saved theme $saved_theme)"; fi
bin/theme.sh "$saved_theme" --no-save >/dev/null 2>&1 || true

# T-16 attributions file + token-based theming in the html
t="T-16 ATTRIBUTIONS.md present; html uses CSS design tokens (shadcn-style)"
if [ -f ATTRIBUTIONS.md ] && grep -qi 'shadcn' ATTRIBUTIONS.md && grep -qi 'macAssay' ATTRIBUTIONS.md && \
   grep -qi 'mac_audit' ATTRIBUTIONS.md && grep -qi 'SOFA' ATTRIBUTIONS.md && \
   grep -q -- '--background' html/latest.html && grep -q 'data-palette="' html/latest.html && \
   grep -q -- '--radius' html/latest.html && [ "$(grep -c 'health [0-9]*/100' html/latest.html)" = 0 ] && grep -q 'class="dash"' html/latest.html; then
  ok "$t"
else bad "$t"; fi

# ---- audit regression locks (2026-11-28) -----------------------------------
# These extract the REAL check blocks from bin/daily-check.sh and run them on
# fixtures (stubbed commands or a throwaway HOME). If a refactor moves a block,
# the extraction anchor breaks and the test FAILS loudly — never a silent pass.

extract_block() {
  awk -v s="$2" -v e="$3" '$0 ~ s {f=1} f {print} f && $0 ~ e {exit}' "$1"
}

# T-17 no corruption artifacts: placeholder tokens in docs, unicode escapes in scripts
t="T-17 no corruption artifacts (placeholder tokens, unicode escapes)"
# docs/tests.md and docs/bug-history.md legitimately NAME these artifacts; bash 3.2
# printf cannot interpret \uXXXX, so any such escape in a script prints as garbage.
pat_pp='@''P''@'
pat_u='\\''u''00b7'
pat_hex='\\''u[0-9a-fA-F]{4}'
hits=$( ( git grep -l -e "$pat_pp"  -- '*.md' ':!docs/tests.md' ':!docs/bug-history.md'
          git grep -l -e "$pat_u"   -- '*.md' ':!docs/tests.md' ':!docs/bug-history.md' 'bin/*' run.command
          git grep -lE "$pat_hex"   -- 'bin/*' run.command ) 2>/dev/null | sort -u | wc -l | tr -d ' ' )
[ "$hits" = 0 ] && ok "$t" || bad "$t" "$hits file(s) still carry corruption artifacts"

# T-18 spec §5 rows well-formed: exactly 10 cells, ID in the FIRST cell.
# (list-checks only flags rows with FEWER than 10 cells; the double-pipe
# corruption class produced an empty first cell and slipped through as "drift")
t="T-18 spec §5 rows well-formed (exactly 10 cells, ID first)"
badrows=$(awk '
  {
    line=$0; gsub(/\\\|/, "@P@", line)
    if (line !~ /^\|/) next
    n = split(line, a, "|")
    id1 = a[2]; gsub(/^ +| +$/, "", id1)
    id2 = a[3]; gsub(/^ +| +$/, "", id2)
    if (id1 ~ /^(SEC|UPD|VUL|HLT|BKP|SRV|CFG)-[0-9]+$/) {
      if (n != 12) print NR ": " $0
    } else if (id2 ~ /^(SEC|UPD|VUL|HLT|BKP|SRV|CFG)-[0-9]+$/) {
      print NR ": " $0
    }
  }' docs/daily-agent.md)
if [ -z "$badrows" ]; then ok "$t"; else bad "$t" "$(printf '%s' "$badrows" | head -1 | cut -c1-60)"; fi

# T-19 SEC-02 decision table on the real block: weakened SIP must FAIL
# (audit fix: "enabled (Custom Configuration)" used to count as enabled)
t="T-19 SEC-02 rejects weakened SIP (Custom Configuration)"
block=$(extract_block bin/daily-check.sh '^sip_status=' '^fi$')
if [ -n "$block" ] && printf '%s' "$block" | grep -q 'SEC-02'; then
  sip_case() (
    SIP="$1"
    csrutil() { printf '%s' "$SIP"; }
    emit() { printf '%s|%s' "$1" "$2"; }
    unverified() { emit "$1" unverified; }
    eval "$block"
  )
  a=$(sip_case 'System Integrity Protection status: enabled.')
  b=$(sip_case 'System Integrity Protection status: enabled (Custom Configuration)')
  c=$(sip_case 'System Integrity Protection status: disabled')
  d=$(sip_case '')
  if [ "$a" = 'SEC-02|pass' ] && [ "$b" = 'SEC-02|fail' ] && \
     [ "$c" = 'SEC-02|fail' ] && [ "$d" = 'SEC-02|fail' ]; then
    ok "$t"
  else bad "$t" "enabled=$a custom=$b disabled=$c empty=$d"; fi
else bad "$t" "anchor broke: SEC-02 block not found in bin/daily-check.sh"; fi

# T-20 UPD-06 reads real XProtect versions with defaults, never a pkgutil shortcut
# (audit fix: the pkgutil grep always returned 0 on macOS 26 — a fake pass)
t="T-20 UPD-06 reads real XProtect versions (payloads + config)"
block=$(extract_block bin/daily-check.sh '^xp_payloads=' '^fi$')
if [ -n "$block" ] && printf '%s' "$block" | grep -q 'defaults read' && \
   ! printf '%s' "$block" | grep -q 'pkgutil'; then
  upd_case() (
    UPD_P="$1"; UPD_C="$2"
    defaults() {
      case "$*" in
        *XProtect.app*)
          if [ "$UPD_P" = ok ]; then echo 2103; else return 1; fi ;;
        *XProtect.meta.plist*)
          if [ "$UPD_C" = ok ]; then echo 5287; else return 1; fi ;;
        *) return 1 ;;
      esac
    }
    emit() { printf '%s|%s|%s' "$1" "$2" "$3"; }
    unverified() { emit "$1" unverified "?"; }
    eval "$block"
  )
  a=$(upd_case ok ok)          # both versions readable
  b=$(upd_case missing missing) # neither readable -> unverified, not a fake number
  c=$(upd_case ok missing)      # one readable -> info with the '?' fallback
  if [ "$a" = 'UPD-06|info|payloads 2103 · config 5287' ] && \
     [ "$b" = 'UPD-06|unverified|?' ] && \
     [ "$c" = 'UPD-06|info|payloads 2103 · config ?' ]; then
    ok "$t"
  else bad "$t" "both=$a none=$b half=$c"; fi
else bad "$t" "anchor broke or a pkgutil shortcut is back"; fi

# T-21 HLT-07 crash scan excludes the Retired folder (real find on a fixture HOME)
t="T-21 HLT-07 crash scan excludes Retired"
block=$(extract_block bin/daily-check.sh '^crashes=' '^fi$')
if [ -n "$block" ] && printf '%s' "$block" | grep -q 'HLT-07'; then
  hlt_case() (
    HOME="$1"
    emit() { printf '%s|%s|%s' "$1" "$2" "$3"; }
    unverified() { emit "$1" unverified "?"; }
    eval "$block"
  )
  fx1=$(mktemp -d -t hlt1) || exit 64
  fx2=$(mktemp -d -t hlt2) || exit 64
  mkdir -p "$fx1/Library/Logs/DiagnosticReports/Retired" "$fx2/Library/Logs/DiagnosticReports/Retired"
  touch "$fx1/Library/Logs/DiagnosticReports/fresh.ips" "$fx1/Library/Logs/DiagnosticReports/Retired/old.ips"
  touch "$fx2/Library/Logs/DiagnosticReports/Retired/only.ips"
  a=$(hlt_case "$fx1")   # 1 fresh + 1 retired -> warn 1
  b=$(hlt_case "$fx2")   # only retired      -> pass 0 (regression lock on the exclusion)
  rm -rf "$fx1" "$fx2"
  if [ "$a" = 'HLT-07|warn|1' ] && [ "$b" = 'HLT-07|pass|0' ]; then
    ok "$t"
  else bad "$t" "fresh+retired=$a only-retired=$b (want warn|1, pass|0)"; fi
else bad "$t" "anchor broke: HLT-07 block not found"; fi

# T-22 SRV-03 counts all three launchd surfaces; an independent recount agrees
# (audit fix: only ~/Library/LaunchAgents was counted; recount uses find, not ls)
t="T-22 SRV-03 counts 3 launchd surfaces (independent recount)"
block=$(extract_block bin/daily-check.sh '^n_agents=' '^emit SRV-03 ')
if [ -n "$block" ] && printf '%s' "$block" | grep -q 'SRV-03' && \
   printf '%s' "$block" | grep -q 'Library/LaunchAgents' && \
   printf '%s' "$block" | grep -q 'Library/LaunchDaemons' && \
   printf '%s' "$block" | grep -q 'ls -1'; then
  srv_case() (
    emit() { printf '%s' "$3"; }
    unverified() { emit "$1" unverified "?"; }
    eval "$block"
  )
  out=$(srv_case)
  exp=$(( $(find "$HOME/Library/LaunchAgents" -maxdepth 1 -mindepth 1 '!' -name '.*' 2>/dev/null | grep -c . || true) \
        + $(find /Library/LaunchAgents    -maxdepth 1 -mindepth 1 '!' -name '.*' 2>/dev/null | grep -c . || true) \
        + $(find /Library/LaunchDaemons   -maxdepth 1 -mindepth 1 '!' -name '.*' 2>/dev/null | grep -c . || true) ))
  if [ "$out" = "$exp across 3 surfaces" ]; then
    ok "$t"
  else bad "$t" "script='$out' recount='$exp across 3 surfaces'"; fi
else bad "$t" "anchor broke or a launchd surface went missing"; fi

# T-23 BKP-06 snapshot count must exclude the tmutil header line
t="T-23 BKP-06 snapshot count ignores the tmutil header"
block=$(extract_block bin/daily-check.sh '^snaps=' '^emit BKP-06 ')
if [ -n "$block" ] && printf '%s' "$block" | grep -q 'BKP-06'; then
  bkp_case() (
    emit() { printf '%s' "$3"; }
    unverified() { emit "$1" unverified "?"; }
    eval "$block"
  )
  out=$(bkp_case)
  exp=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com.apple.TimeMachine')
  if [ "$out" = "$exp" ]; then ok "$t"; else bad "$t" "script='$out' recount='$exp' (wc -l counts the header)"; fi
else bad "$t" "anchor broke: BKP-06 block not found"; fi

# T-24 SEC-24 must read the SYSTEM loginwindow domain (path-aware stub: only a
# /Library/Preferences read can see a hook — the old user-domain read was blind to it)
t="T-24 SEC-24 login hook check reads /Library/Preferences"
block=$(extract_block bin/daily-check.sh '^lh=' '^fi$')
if [ -n "$block" ] && printf '%s' "$block" | grep -q 'SEC-24'; then
  lh_case() (
    HOOK="$1"
    defaults() {
      case "$*" in
        *"/Library/Preferences/com.apple.loginwindow"*) [ -n "$HOOK" ] && printf '%s' "$HOOK" || return 1 ;;
        *) return 1 ;;
      esac
    }
    emit() { printf '%s|%s|%s' "$1" "$2" "$3"; }
    unverified() { emit "$1" unverified "?"; }
    eval "$block"
  )
  a=$(lh_case /tmp/rogue-hook.sh)
  b=$(lh_case '')
  if [ "$a" = 'SEC-24|fail|/tmp/rogue-hook.sh' ] && [ "$b" = 'SEC-24|pass|unset' ]; then
    ok "$t"
  else bad "$t" "hook-present=$a no-hook=$b (user-domain read would miss the hook)"; fi
else bad "$t" "anchor broke: SEC-24 block not found"; fi

# T-25 SEC-27: a crontab with only comments is a pass, never a warn with 0 entries
t="T-25 SEC-27 empty crontab passes (no warn with 0)"
block=$(extract_block bin/daily-check.sh '^if crontab -l' '^fi$')
if [ -n "$block" ] && printf '%s' "$block" | grep -q 'SEC-27'; then
  cr_case() (
    CRONFIX="$1"
    crontab() {
      case "$1" in
        -l) if [ -n "$CRONFIX" ]; then printf '%s\n' "$CRONFIX"; else return 1; fi ;;
        *) return 0 ;;
      esac
    }
    emit() { printf '%s|%s|%s' "$1" "$2" "$3"; }
    unverified() { emit "$1" unverified "?"; }
    eval "$block"
  )
  a=$(cr_case '# only a comment')
  b=$(cr_case '')
  c=$(cr_case '0 3 * * * /usr/bin/true')
  if [ "$a" = 'SEC-27|pass|no active entries' ] && [ "$b" = 'SEC-27|pass|none' ] && [ "$c" = 'SEC-27|warn|1' ]; then
    ok "$t"
  else bad "$t" "comments-only=$a no-crontab=$b one-entry=$c"; fi
else bad "$t" "anchor broke: SEC-27 block not found"; fi

# T-26 REQ-RPT-06: --quiet prints exactly one line, the .md path — run.command's
# "open Vibe primed with the report" flow depends on it (it does [ -f "$md" ])
t="T-26 status-report --quiet prints exactly one path line"
out=$(bin/status-report.sh --no-refresh --quiet 2>/dev/null)
nlines=$(printf '%s\n' "$out" | wc -l | tr -d ' ')
if [ "$nlines" = 1 ] && printf '%s' "$out" | grep -qE '^reports/status-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}\.md$' && [ -f "$out" ]; then
  ok "$t"
else bad "$t" "got '$out' (want one existing reports/status-<stamp>.md line)"; fi

# T-27 documentation style (AGENTS.md "Documentation style", Google Markdown guide):
# every tracked .md — one H1, blank lines around headings, prose <= 80 cols (links,
# tables, headings, code exempt), fenced code with a language, no trailing
# whitespace, real numbering in ordered lists, and every table's header,
# separator and rows sharing one cell count (a mismatch renders the table
# as plain text — found in docs/checks.md 2026-11-30)
t="T-27 markdown style lint on all tracked .md"
lintprog=$(mktemp -t mdlint) || exit 64
cat >"$lintprog" <<'PYEOF'
import re, sys
bad = 0
for f in sys.stdin.read().split():
    lines = open(f, encoding='utf-8').read().splitlines()
    # YAML frontmatter (a skill's SKILL.md) is metadata: its one-line description
    # cannot be wrapped without changing the schema, so it is not prose.
    fm_end = 0
    if lines and lines[0].strip() == '---':
        for j, ln in enumerate(lines[1:], 2):
            if ln.strip() == '---':
                fm_end = j
                break
    in_code = False; h1 = 0; prev = None; issues = []; heads = []; tbl = []
    for i, ln in enumerate(lines, 1):
        if i <= fm_end:
            continue
        if ln != ln.rstrip(): issues.append(f'{i}: trailing whitespace')
        if ln.strip().startswith('```'):
            if not in_code and ln.strip() == '```': issues.append(f'{i}: fence without language')
            in_code = not in_code; continue
        if in_code: continue
        if re.match(r'^#+\s', ln):
            if re.match(r'^#(?!#)\s', ln): h1 += 1
            if i > 1 and lines[i-2].strip() != '': issues.append(f'{i}: no blank line before heading')
            heads.append((i, ln.strip()))
        if re.match(r'^#{3,4}\s', ln) and not re.match(r'^#{1,2}\s', ln) and h1 == 0:
            issues.append(f'{i}: heading before the H1')
        if len(ln) > 80 and not ln.lstrip().startswith(('|', '#')) and 'http' not in ln:
            issues.append(f'{i}: prose line > 80 chars')
        m = re.match(r'^(\s*)(\d+)\.\s', ln)
        if m:
            if prev and m.group(1) == prev[0] and int(m.group(2)) != prev[1] + 1:
                issues.append(f'{i}: lazy list numbering')
            prev = (m.group(1), int(m.group(2)))
        else:
            prev = None
        # table structure: every row of a block must have the same cell count
        # as the header, or Markdown renders the table as plain text
        if ln.lstrip().startswith('|'):
            ncells = len(re.findall(r'(?<!\\)\|', ln)) - 1
            tbl.append((i, ncells, bool(re.fullmatch(r'(\|[:\-\s]+)+\|?', ln))))
        else:
            if len(tbl) >= 2 and tbl[1][2]:
                for ti, tn, _ in tbl:
                    if tn != tbl[0][1]:
                        issues.append(f'{ti}: table cell count {tn} != header {tbl[0][1]}')
            tbl = []
    if len(tbl) >= 2 and tbl[1][2]:
        for ti, tn, _ in tbl:
            if tn != tbl[0][1]:
                issues.append(f'{ti}: table cell count {tn} != header {tbl[0][1]}')
    if h1 != 1: issues.append(f'H1 count = {h1}, want exactly 1')
    seen = {}
    for i, h in heads:
        if h in seen:
            issues.append(f'{i}: duplicate heading {h[:40]!r} (first at line {seen[h]})')
        else:
            seen[h] = i
    if issues:
        bad += 1
        print(f'{f}: ' + '; '.join(issues[:4]))
sys.exit(1 if bad else 0)
PYEOF
out=$(git ls-files '*.md' | python3 "$lintprog")
rc=$?
rm -f "$lintprog"
[ "$rc" = 0 ] && ok "$t" || bad "$t" "$(printf '%s' "$out" | head -3)"

# T-28 privacy lint: no machine-specific data in tracked files (AGENTS.md rule):
# account home paths (/Users/<name> except placeholders), the machine hostname,
# the account name, private LAN ranges, private-repo references
t="T-28 no machine-specific data in tracked files"
lintprog2=$(mktemp -t privlint) || exit 64
cat >"$lintprog2" <<'PYEOF'
import os, re, sys
host = os.uname().nodename
user = os.environ.get('USER', '')
pats = [
    (re.compile(r'/Users/(?!(you|owner|user|example|someuser)\b)[a-z0-9_.-]+', re.I), 'account home path'),
    (re.compile(r'\b192\.168\.\d+\.\d+\b|\b10\.\d+\.\d+\.\d+\b'), 'private LAN IP'),
    # literals split so this file never matches its own patterns (same trick as T-17)
    (re.compile('Home' + 'lab|AI Pro' + 'jects|mymac-da' + 'ily|Mac-Mig' + 'uel', re.I), 'private repo/machine reference'),
]
if host and len(host) > 3: pats.append((re.compile(re.escape(host), re.I), 'machine hostname'))
if user and len(user) > 3: pats.append((re.compile(r'\b' + re.escape(user) + r'\b', re.I), 'account name'))
bad = 0
for f in sys.stdin.read().split():
    if f == 'LICENSE': continue  # copyright holder name is intentional there
    try: text = open(f, encoding='utf-8', errors='replace').read()
    except OSError: continue
    for i, ln in enumerate(text.splitlines(), 1):
        for rx, what in pats:
            if rx.search(ln):
                print(f'{f}:{i}: {what}: {ln.strip()[:70]}'); bad += 1; break
sys.exit(1 if bad else 0)
PYEOF
out=$(git ls-files | python3 "$lintprog2")
rc=$?
rm -f "$lintprog2"
[ "$rc" = 0 ] && ok "$t" || bad "$t" "$(printf '%s' "$out" | head -3)"

# T-29 retention: GFS windows (daily/weekly/monthly) plus every year kept forever
t="T-29 GFS retention keeps yearly snapshots forever"
fx=$(mktemp -d -t ret) || exit 64
makefx=$(mktemp -t retfx) || exit 64
cat >"$makefx" <<'PYEOF'
import datetime, os, sys
d = sys.argv[1]
day = datetime.date.fromisoformat('2026-11-01')
for _ in range(20):
    open(os.path.join(d, 'checks-%s-0800.json' % day), 'w').write('{}')
    day += datetime.timedelta(days=1)
for s in ('report-2025-03-10-0800.json', 'report-2025-11-02-0800.json',
          'checks-2024-06-01-0800.json', '2026-11-19.md'):
    open(os.path.join(d, s), 'w').write('x')
for s in ('latest.md', 'latest.html', 'latest.json', 'help.html'):
    open(os.path.join(d, s), 'w').write('x')
PYEOF
python3 "$makefx" "$fx" && rm -f "$makefx"
before=$(ls "$fx" | wc -l | tr -d ' ')
bin/retention.sh --dir "$fx" --now 2026-11-20-1200 --daily 14 --weekly 8 --monthly 12 --dry-run >/dev/null 2>&1
dry=$(ls "$fx" | wc -l | tr -d ' ')
out=$(bin/retention.sh --dir "$fx" --now 2026-11-20-1200 --daily 14 --weekly 8 --monthly 12 2>&1)
after=$(ls "$fx" | wc -l | tr -d ' ')
again=$(bin/retention.sh --dir "$fx" --now 2026-11-20-1200 --daily 14 --weekly 8 --monthly 12 2>&1)
kept=0
[ -f "$fx/checks-2026-11-01-0800.json" ] && [ -f "$fx/checks-2024-06-01-0800.json" ] && \
  [ -f "$fx/report-2025-11-02-0800.json" ] && [ -f "$fx/2026-11-19.md" ] && kept=1
pruned=0
[ ! -f "$fx/checks-2026-11-02-0800.json" ] && [ ! -f "$fx/checks-2026-11-06-0800.json" ] && \
  [ ! -f "$fx/report-2025-03-10-0800.json" ] && pruned=1
sent=0
[ -f "$fx/latest.md" ] && [ -f "$fx/latest.json" ] && [ -f "$fx/help.html" ] && sent=1
if [ "$before" = 28 ] && [ "$dry" = 28 ] && [ "$after" = 22 ] && [ "$kept" = 1 ] && \
   [ "$pruned" = 1 ] && [ "$sent" = 1 ] && \
   printf '%s' "$out" | grep -q 'deleted 6 files' && \
   printf '%s' "$again" | grep -q 'deleted 0 files'; then
  ok "$t"
else bad "$t" "before=$before dry=$dry after=$after kept=$kept pruned=$pruned sentinels=$sent"; fi
rm -rf "$fx"

# the html/ pass: old status pages rotate, the site's own pages never do
fx2=$(mktemp -d -t ret2) || exit 64
for d in 2026-09-01 2026-11-19 2026-11-20; do : >"$fx2/status-$d-0800.html"; done
for keep in index.html latest.html help.html requirements.html version-notes.html; do : >"$fx2/$keep"; done
# --monthly 1: with the real 12-month window a September page is still inside it,
# so the fixture shrinks the window to prove the pruning rather than the arithmetic
out2=$(bin/retention.sh --dir "$fx2" --now 2026-11-20-1200 --daily 14 --weekly 8 --monthly 1 2>&1)
html_ok=0
[ -f "$fx2/index.html" ] && [ -f "$fx2/latest.html" ] && [ -f "$fx2/help.html" ] && \
  [ -f "$fx2/requirements.html" ] && [ -f "$fx2/version-notes.html" ] && \
  [ -f "$fx2/status-2026-11-20-0800.html" ] && \
  [ ! -f "$fx2/status-2026-09-01-0800.html" ] && html_ok=1
if [ "$html_ok" = 1 ] && printf '%s' "$out2" | grep -q 'deleted 1 files'; then
  ok "T-29b GFS rotates html/ too, and never the doc pages"
else bad "T-29b GFS rotates html/ too, and never the doc pages" "kept=$html_ok out=$(printf '%s' "$out2" | tail -1)"; fi
rm -rf "$fx2"

# T-30 the HTML site: index + one page per tracked doc, all script-free, all linked
t="T-30 html/ site: index, one page per doc, back-links, zero <script>"
site=$(mktemp -d -t site) || exit 64
bin/build-html.sh --dir "$site" --quiet >/dev/null 2>&1; rcsite=$?
docs=$(git ls-files '*.md' | grep -cv '^local')
pages=$(ls "$site"/*.html 2>/dev/null | wc -l | tr -d ' ')
scripted=$(grep -l '<script' "$site"/*.html 2>/dev/null | wc -l | tr -d ' ')
noindex=$(grep -L 'href="index.html"' "$site"/*.html 2>/dev/null | sed 's|.*/||' | grep -cv '^index.html$')
quick=$(grep -c 'id="quick-start"' "$site/help.html" 2>/dev/null)
notoggle=$(grep -L 'class="ttbtn"' "$site"/*.html 2>/dev/null | wc -l | tr -d ' ')
right=$(grep -l 'top: .8em; right: 1em' "$site"/*.html 2>/dev/null | wc -l | tr -d ' ')
index_links=$(grep -o 'href="[a-z0-9-]*\.html"' "$site/index.html" 2>/dev/null | sort -u | wc -l | tr -d ' ')
if [ "$rcsite" = 0 ] && [ "$scripted" = 0 ] && [ "$noindex" = 0 ] && [ "$quick" -ge 1 ] && \
   [ "$notoggle" = 0 ] && [ "$right" = "$pages" ] && \
   [ "$pages" -ge "$docs" ] && [ "$index_links" -ge "$docs" ]; then
  ok "$t"
else bad "$t" "rc=$rcsite pages=$pages docs=$docs scripted=$scripted no-backlink=$noindex notoggle=$notoggle right=$right index_links=$index_links"; fi
rm -rf "$site"

# T-31 no dead links: every relative href in html/ points at a file that exists
t="T-31 every relative link in html/ resolves"
lint=$(mktemp -t linklint) || exit 64
cat >"$lint" <<'LINTEOF'
import os, re, sys
d = sys.argv[1]
bad = 0
for fn in sorted(os.listdir(d)):
    if not fn.endswith('.html'):
        continue
    text = open(os.path.join(d, fn), encoding='utf-8', errors='replace').read()
    for href in re.findall(r'(?:href|src)="([^"]+)"', text):
        if re.match(r'^(https?:|mailto:|data:|#)', href):
            continue
        target = href.split('#')[0]
        if target and not os.path.exists(os.path.join(d, target)):
            print('%s -> %s' % (fn, href)); bad += 1
sys.exit(1 if bad else 0)
LINTEOF
bin/help.sh --render-only --quiet >/dev/null 2>&1 || true
out=$(python3 "$lint" html); rc=$?
rm -f "$lint"
[ "$rc" = 0 ] && ok "$t" || bad "$t" "$(printf '%s' "$out" | head -3)"

# T-32 auto follows the hour: same palette for the report page and a doc page
t="T-32 auto = light 07:00-18:59, dark otherwise (report and doc pages agree)"
d3=$(mktemp -d -t hour) || exit 64
MYMAC_THEME_HOUR=3 REPORT_THEME=auto bin/report-html.sh reports/latest.md "$d3/night.html" >/dev/null 2>&1
MYMAC_THEME_HOUR=3 REPORT_THEME=auto bin/render-md.sh README.md "$d3/night-doc.html" >/dev/null 2>&1
MYMAC_THEME_HOUR=12 REPORT_THEME=auto bin/report-html.sh reports/latest.md "$d3/noon.html" >/dev/null 2>&1
MYMAC_THEME_HOUR=12 REPORT_THEME=auto bin/render-md.sh README.md "$d3/noon-doc.html" >/dev/null 2>&1
MYMAC_THEME_HOUR=19 REPORT_THEME=auto bin/report-html.sh reports/latest.md "$d3/evening.html" >/dev/null 2>&1
hours=0
grep -q 'data-palette="dark"' "$d3/night.html" && grep -q 'data-palette="dark"' "$d3/night-doc.html" && \
  grep -q 'data-palette="light"' "$d3/noon.html" && grep -q 'data-palette="light"' "$d3/noon-doc.html" && \
  grep -q 'data-palette="dark"' "$d3/evening.html" && \
  grep -q 'data-hour="3"' "$d3/night.html" && \
  ! grep -q 'prefers-color-scheme' "$d3/night.html" && hours=1
rm -rf "$d3"
if [ "$hours" = 1 ]; then ok "$t"; else bad "$t" "palette did not follow the hour"; fi

# T-33 the report options hand you the HTML page (MYMAC_NO_OPEN=1 prints instead)
t="T-33 status/fast/report hand the HTML page over instead of only text"
p1=$(MYMAC_NO_OPEN=1 ./run.command fast open 2>/dev/null | tail -1)
p2=$(MYMAC_NO_OPEN=1 ./run.command report open 2>/dev/null | tail -1)
hand=1
[ "$p1" = html/latest.html ] && [ -f "$p1" ] || hand=0
case "$p2" in
  html/agent-*.html|html/latest.html) [ -f "$p2" ] || hand=0 ;;
  *) hand=0 ;;
esac
if [ "$hand" = 1 ]; then ok "$t"; else bad "$t" "fast→'$p1' report→'$p2'"; fi

# T-34 table cells may contain pipes: escaped (\|) and inside `code` (the SEC-13 row
# of the agent report is one long shell command and used to explode into 9 columns)
t="T-34 render-md keeps escaped and in-code pipes inside their cell"
fx3=$(mktemp -d -t pipes) || exit 64
cat >"$fx3/f.md" <<'MDEOF'
# Pipe fixture

| ID | What | Command |
|---|---|---|
| SEC-13 | two roots | `openssl crl2pkcs7 \| grep -Eci 'AAA\|emSign'` |
| RAW-1 | bare code pipe | `a | b` |
| SHORT | one cell short |
MDEOF
bin/render-md.sh "$fx3/f.md" "$fx3/f.html" >/dev/null 2>&1
counts=$(grep -o '<tr>' "$fx3/f.html" | wc -l | tr -d ' ')
cells=$(python3 - "$fx3/f.html" <<'PYEOF'
import re, sys
text = open(sys.argv[1], encoding='utf-8').read()
sizes = {len(re.findall(r'<t[dh][ >]', row)) for row in re.findall(r'<tr>.*?</tr>', text)}
print(','.join(str(n) for n in sorted(sizes)))
PYEOF
)
kept=0
grep -q "grep -Eci 'AAA|emSign'" "$fx3/f.html" && grep -q '<code>a | b</code>' "$fx3/f.html" && kept=1
# the report renderer must obey the same rule
bin/report-html.sh "$fx3/f.md" "$fx3/f-report.html" >/dev/null 2>&1
cells2=$(python3 - "$fx3/f-report.html" <<'PYEOF'
import re, sys
text = open(sys.argv[1], encoding='utf-8').read()
sizes = {len(re.findall(r'<t[dh][ >]', row)) for row in re.findall(r'<tr>.*?</tr>', text)}
print(','.join(str(n) for n in sorted(sizes)))
PYEOF
)
rm -rf "$fx3"
if [ "$counts" = 4 ] && [ "$cells" = 3 ] && [ "$cells2" = 3 ] && [ "$kept" = 1 ]; then
  ok "$t"
else bad "$t" "rows=$counts render-md=$cells report-html=$cells2 pipes-kept=$kept"; fi

# T-35 the Vibe option is a user option, and the session gets the report + the skill
t="T-35 Vibe session receives the report and the improve-mac-health skill"
sk=".vibe/skills/improve-mac-health/SKILL.md"
fname=$(sed -n 's/^name: *//p' "$sk" 2>/dev/null | head -1)
fdesc=$(sed -n 's/^description: *//p' "$sk" 2>/dev/null | head -1)
vb=$(mktemp -d -t vibestub) || exit 64
printf '#!/bin/bash\nprintf "%%s\\n" "$*" > "%s/args"\n' "$vb" >"$vb/vibe"
chmod +x "$vb/vibe"
PATH="$vb:$PATH" MYMAC_VIBE_NO_REFRESH=1 MYMAC_NO_OPEN=1 ./run.command vibe >/dev/null 2>&1
args=$(cat "$vb/args" 2>/dev/null)
rm -rf "$vb"
vibe_menu=$(sed -n '/EVERYDAY/,/ADMIN/p' run.command | grep -c 'run_vibe\|Vibe —')
ok35=1
[ "$fname" = "improve-mac-health" ] || ok35=0
[ -n "$fdesc" ] && [ "${#fdesc}" -le 1024 ] || ok35=0
printf '%s' "$args" | grep -q '@reports/.*\.md' || ok35=0
printf '%s' "$args" | grep -q 'improve-mac-health' || ok35=0
printf '%s' "$args" | grep -q -- '--trust' || ok35=0
[ "$vibe_menu" -ge 1 ] || ok35=0
# the skill must offer work in two groups and explain each item
grep -q 'I can do now' "$sk" || ok35=0
grep -q 'We do together' "$sk" || ok35=0
grep -qi 'reversible' "$sk" || ok35=0
grep -qi 'undone\|undoes' "$sk" || ok35=0
grep -qi 'before and after\|before/after' "$sk" || ok35=0
# the skill must teach verification with the real scripts: re-measure before
# offering, read the row after, and never treat a blind read as a pass
grep -q 'run.command check' "$sk" || ok35=0
grep -q 'run.command status' "$sk" || ok35=0
grep -q "checks-\*.json" "$sk" || ok35=0
grep -q 'fast` page' "$sk" || ok35=0
grep -q 'stale page is how a skill' "$sk" || ok35=0
grep -q 'unknown, not good' "$sk" || ok35=0
if [ "$ok35" = 1 ]; then
  ok "$t"
else bad "$t" "name='$fname' desc-len=${#fdesc} menu=$vibe_menu args='$(printf '%s' "$args" | cut -c1-90)'"; fi

# T-36 the README explains how to drive it with Vibe, and what is not portable
t="T-36 README documents the Vibe workflow and its limits"
r=README.md
doc=1
grep -q '^## Using it with Vibe' "$r" || doc=0
grep -q './run.command vibe' "$r" || doc=0
grep -q '/improve-mac-health' "$r" || doc=0
grep -q 'data, never' "$r" || doc=0
grep -q 'untested with anything else' "$r" || doc=0
grep -q 'MYMAC_VIBE_ARGS' "$r" || doc=0
[ "$doc" = 1 ] && ok "$t" || bad "$t" "README lost part of the Vibe guidance"

# T-37 BKP-02: a running backup is progress (not "none"), and a blind latestbackup
# is unverified. The block is the code that ships; tmutil is stubbed.
t="T-37 BKP-02 reports backup progress and stays honest when blind"
bkp=$(extract_block bin/daily-check.sh '^# BKP-02 start' '^# BKP-02 end')
if [ -z "$bkp" ]; then
  bad "$t" "anchor broke: BKP-02 block not found"
else
  st_run='Backup session status:
{
    BackupPhase = Copying;
    FirstBackup = 1;
    Running = 1;
    Progress =     {
        Percent = "0.047";
        totalBytes = 358670209024;
    };
}'
  st_idle='Backup session status:
{
    Running = 0;
}'
  fda='tmutil: latestbackup requires Full Disk Access privileges.'
  # bash 3.2 cannot use digit-leading variable names; pass through env instead
  run_case_env() (
    export STATUS_TXT="$1" LATEST_TXT="$2" LATEST_RC="$3"
    tmutil() {
      case "$1" in
        status) printf '%s\n' "$STATUS_TXT" ;;
        latestbackup) printf '%s\n' "$LATEST_TXT"; return "$LATEST_RC" ;;
      esac
    }
    emit() { printf '%s %s|%s\n' "$1" "$2" "$3"; }
    unverified() { printf '%s unverified|%s\n' "$1" "$2"; }
    eval "$bkp"
  )
  got_run=$(run_case_env "$st_run" "$fda" 80)
  got_blind=$(run_case_env "$st_idle" "$fda" 80)
  got_ok=$(run_case_env "$st_idle" "/Volumes/Backups/2026-11-29-100000/Mac.sparsebundle" 0)
  got_none=$(run_case_env "$st_idle" "" 0)
  # tmutil reports no totalBytes until it knows the size: say so, instead of the
  # "0.0% of 0 GiB" the 12:53 analysis reported
  st_nosize='Backup session status:
{
    BackupPhase = Copying;
    FirstBackup = 1;
    Running = 1;
    Progress =     {
        Percent = "0";
    };
}'
  got_nosize=$(run_case_env "$st_nosize" "$fda" 80)
  o=1
  printf '%s' "$got_run" | grep -q '^BKP-02 warn|first backup in progress, 4.7% of 334 GiB' || o=0
  printf '%s' "$got_blind" | grep -q '^BKP-02 unverified|tmutil latestbackup needs Full Disk Access' || o=0
  printf '%s' "$got_none" | grep -q '^BKP-02 fail|none' || o=0
  printf '%s' "$got_nosize" | grep -q 'size not yet reported' || o=0
  printf '%s' "$got_nosize" | grep -q 'of 0 GiB' && o=0
  [ -n "$got_ok" ] || o=0
  if [ "$o" = 1 ]; then
    ok "$t"
  else
    bad "$t" "run='$got_run' blind='$got_blind' none='$got_none' ok='$got_ok'"
  fi
fi

# T-38 CFG-04 really diffs the allowlists (it used to print disk free, an
# `info` row advertising a comparison nobody made). The real block runs against
# stubbed sets and a throwaway STATE, so the machine and state/ are untouched.
t="T-38 CFG-04 diffs the allowlists against a blessed baseline"
cfg4=$(extract_block bin/daily-check.sh '^# CFG-04 start' '^# CFG-04 end')
if [ -z "$cfg4" ]; then
  bad "$t" "anchor broke: CFG-04 block not found"
elif grep -q 'disk headroom' <<EOB
$cfg4
EOB
then
  bad "$t" "CFG-04 still emits disk headroom (HLT-01 owns that)"
else
  d38=$(mktemp -d -t cfg4) || exit 64
  mkdir -p "$d38/empty" "$d38/withbase"
  printf '%s\n' '{"listeners":["a:1"],"agents":["x","y"],"doctors":["Warning: one"]}' \
    >"$d38/withbase/allowlists.json"
  cp "$d38/withbase/allowlists.json" "$d38/same.json"
  jq '.agents += ["new.agent"]' "$d38/same.json" >"$d38/add.json"
  jq '.agents -= ["y"]' "$d38/same.json" >"$d38/rem.json"
  run_cfg4() (                       # $1 = STATE dir, $2 = current sets file
    ROOT="$PWD"
    STATE="$1"
    DOCTOR_TXT=""
    export MYMAC_ALLOWLIST_SETS="$2"
    emit() { printf '%s %s|%s\n' "$1" "$2" "$3"; }
    unverified() { printf '%s unverified|%s\n' "$1" "$2"; }
    eval "$cfg4"
  )
  got_none=$(run_cfg4 "$d38/empty" "$d38/same.json")
  got_same=$(run_cfg4 "$d38/withbase" "$d38/same.json")
  got_add=$(run_cfg4 "$d38/withbase" "$d38/add.json")
  got_rem=$(run_cfg4 "$d38/withbase" "$d38/rem.json")
  o=1
  printf '%s' "$got_none" | grep -q '^CFG-04 unverified|no allowlist baseline' || o=0
  printf '%s' "$got_same" | grep -q '^CFG-04 pass|stable' || o=0
  printf '%s' "$got_add" | grep -q '^CFG-04 warn|1 new' || o=0
  printf '%s' "$got_rem" | grep -q '^CFG-04 info|1 gone' || o=0
  # the spec must name the tool the recommendation tells the user to run
  grep -q 'allowlist\.sh' docs/daily-agent.md || o=0
  [ -x bin/allowlist.sh ] || o=0
  rm -rf "$d38"
  if [ "$o" = 1 ]; then
    ok "$t"
  else
    bad "$t" "none='$got_none' same='$got_same' add='$got_add' rem='$got_rem'"
  fi
fi

# T-39 the scheduling decision: two independent cadences. Pure logic, driven by
# temp configs and temp last-run files — state/ untouched.
t="T-39 schedule.sh due: checks and agent cadences are independent"
d39=$(mktemp -d -t sched) || exit 64
_today=$(date +%Y-%m-%d)
_week=$(date +%G-W%V)
_month=$(date +%Y-%m)
printf '{"schedule":{"checks":"daily","agent":"off","hour":0}}\n'     >"$d39/c_off.json"
printf '{"schedule":{"checks":"daily","agent":"weekly","hour":0}}\n'  >"$d39/c_wk.json"
printf '{"schedule":{"checks":"daily","agent":"monthly","hour":0}}\n' >"$d39/c_mo.json"
printf '{"schedule":{"checks":"weekly","agent":"monthly","hour":0}}\n' >"$d39/w_mo.json"
printf '{"schedule":{"checks":"daily","agent":"off","hour":23}}\n'    >"$d39/late.json"
printf '{"at":"x","status":"ok","checks":{"date":"%s","week":"%s","month":"%s"},"agent":{"date":"%s","week":"%s","month":"%s"}}\n' \
  "$_today" "$_week" "$_month" "$_today" "$_week" "$_month" >"$d39/both.json"
printf '{"at":"x","status":"checks-only","checks":{"date":"%s","week":"%s","month":"%s"}}\n' \
  "$_today" "$_week" "$_month" >"$d39/checks.json"
printf '{"at":"x","status":"ok","checks":{"date":"2000-01-01","week":"2000-W01","month":"2000-01"},"agent":{"date":"%s","week":"%s","month":"%s"}}\n' \
  "$_today" "$_week" "$_month" >"$d39/agent_done.json"
printf '{"at":"x","status":"ok","checks":{"date":"2000-01-01","week":"2000-W01","month":"2000-01"},"agent":{"date":"2000-01-01","week":"2000-W01","month":"2000-01"}}\n' \
  >"$d39/old.json"
due39() {             # $1 config, $2 last-run, $3 hour-of-day — prints the answer
  MYMAC_CONFIG="$1" MYMAC_LAST_RUN="$2" MYMAC_NOW_HOUR="$3" \
    bin/schedule.sh due 2>&1
  true
}
o=1
# free half only: covered today -> silent; stale -> checks
due39 "$d39/c_off.json" "$d39/both.json"  12 | grep -q '^not due:' || o=0
due39 "$d39/c_off.json" "$d39/old.json"   12 | grep -q '^due: checks' || o=0
# checks-only run satisfies the checks window and leaves the agent owing
due39 "$d39/c_wk.json"  "$d39/checks.json" 12 | grep -q '^due: full' || o=0
# the case this exists for: daily free checks, monthly analysis already done
due39 "$d39/c_mo.json"  "$d39/agent_done.json" 12 | grep -q '^due: checks' || o=0
# weekly checks + monthly agent, everything covered
due39 "$d39/w_mo.json"  "$d39/both.json"  12 | grep -q '^not due:' || o=0
# quiet hour blocks a 12:00 tick and releases a 23:00 one
due39 "$d39/late.json"  "$d39/old.json"   12 | grep -q '^not due: quiet' || o=0
due39 "$d39/late.json"  "$d39/old.json"   23 | grep -q '^due: checks' || o=0
# the record must be written by the run itself, per cadence
grep -q 'record_run ok' bin/daily-run.sh || o=0
grep -q '\.agent = {date' bin/daily-run.sh || o=0
rm -rf "$d39"
if [ "$o" = 1 ]; then ok "$t"; else bad "$t" "a due/not-due case is wrong"; fi

# T-40 the launchd job: generated, valid, hourly, dry-run writes nothing.
t="T-40 the launchd job: valid plist, hourly tick, dry-run writes nothing"
d40=$(mktemp -d -t schedpl) || exit 64
out40=$(HOME="$d40" bin/schedule.sh install --checks daily --agent weekly \
          --hour 9 --dry-run 2>&1)
printf '%s\n' "$out40" | sed -n '/<?xml/,$p' >"$d40/t.plist"
o=1
plutil -lint "$d40/t.plist" >/dev/null 2>&1 || o=0
grep -q '<string>local.mymac.health</string>' "$d40/t.plist" || o=0
grep -q '/bin/scheduled-run.sh</string>' "$d40/t.plist" || o=0   # absolute path
grep -A1 '<key>StartInterval</key>' "$d40/t.plist" | grep -q '<integer>3600</integer>' || o=0
grep -A1 '<key>RunAtLoad</key>' "$d40/t.plist" | grep -q '<false/>' || o=0
printf '%s' "$out40" | grep -q 'checks daily, agent weekly' || o=0
[ -e "$d40/Library/LaunchAgents/local.mymac.health.plist" ] && o=0   # dry-run wrote one
# both cadences off would install a job that can never do anything
HOME="$d40" bin/schedule.sh install --checks off --agent off --dry-run >/dev/null 2>&1 && o=0
[ -x bin/schedule.sh ] || o=0
[ -x bin/scheduled-run.sh ] || o=0
# the wrapper must dispatch on the mode, not just on "due"
grep -q 'due: full' bin/scheduled-run.sh || o=0
grep -q 'due: checks' bin/scheduled-run.sh || o=0
grep -q -- '--no-agent' bin/scheduled-run.sh || o=0
rm -rf "$d40"
if [ "$o" = 1 ]; then ok "$t"; else bad "$t" "plist or dry-run contract broken"; fi

# T-43 the model picker reads the build's catalogue, not a hardcoded list.
# A fixture catalogue drives it, so the test is the same on any machine.
t="T-43 models.sh lists the catalogue (deduped) and refuses to guess"
d43=$(mktemp -d -t models) || exit 64
cat >"$d43/cat.json" <<'EOJ'
{
  "aaa": {"payload": {"models": [
    {"id": "model-b", "label": "B", "max_context_length": 1000,
     "parameters": {"reasoning": ["low", "high"]}},
    {"id": "model-a", "label": "A", "max_context_length": 2000,
     "parameters": {"reasoning": ["none"]}, "recommended": true}
  ]}},
  "bbb": {"payload": {"models": [
    {"id": "model-b", "label": "B", "max_context_length": 1000,
     "parameters": {"reasoning": ["low", "high"]}}
  ]}}
}
EOJ
o=1
_list=$(MYMAC_MODEL_CATALOGUE="$d43/cat.json" bin/models.sh list 2>&1)
_ids=$(MYMAC_MODEL_CATALOGUE="$d43/cat.json" bin/models.sh ids 2>&1)
printf '%s\n' "$_ids" | grep -qx 'model-a' || o=0
[ "$(printf '%s\n' "$_ids" | grep -c .)" = 2 ] || o=0        # deduped, not 3
printf '%s' "$_list" | grep -q 'recommended' || o=0
printf '%s' "$_list" | grep -q 'low/high' || o=0             # reasoning levels shown
# a missing catalogue must say so and fail, never invent names
MYMAC_MODEL_CATALOGUE="$d43/none.json" bin/models.sh list >/dev/null 2>&1 && o=0
# and check without a model is a usage error, not a silent success
bin/models.sh check >/dev/null 2>&1 && o=0
# the shipped default must be a model the picker can see (when a catalogue exists)
if [ -f "$HOME/.vibe/model_catalog_cache.json" ]; then
  _def=$(jq -r '.agent.model // ""' config.example.json)
  bin/models.sh ids 2>/dev/null | grep -qx "$_def" || o=0
fi
# every entry point must use the *same* fallback, or the docs and the menu
# disagree — whatever the default is this week
_cfg_model=$(jq -r '.agent.model // ""' config.example.json)
[ -n "$_cfg_model" ] || o=0
grep -q "agent.model' '$_cfg_model'" bin/daily-run.sh || o=0
grep -q "'$_cfg_model'" run.command || o=0
rm -rf "$d43"
if [ "$o" = 1 ]; then ok "$t"; else bad "$t" "ids='$(printf '%s' "$_ids" | tr '\n' ' ')'"; fi

# T-41 stage-2 defaults must be arguments the CLI accepts. `low` thinking is
# rejected with HTTP 400 by mistral-medium and `web_search` is not a tool name in
# this build — either one silently kills every unattended run.
t="T-41 stage-2 defaults are accepted by the CLI (thinking + tool names)"
o=1
dr_th=$(grep -o "'\.agent\.thinking' '[a-z]*'" bin/daily-run.sh |
        awk '{print $2}' | tr -d "'" | head -1)
[ -n "$dr_th" ] || o=0
case "$dr_th" in off|low|high|none) : ;; *) o=0 ;; esac
cfg_th=$(jq -r '.agent.thinking // "missing"' config.example.json 2>/dev/null)
case "$cfg_th" in off|low|high|none) : ;; *) o=0 ;; esac
[ "$dr_th" = "$cfg_th" ] || o=0
tools=$(jq -r '.agent.tools[]? // empty' config.example.json 2>/dev/null)
printf '%s\n' "$tools" | grep -qx 'web_search' && o=0
printf '%s' "$tools" | grep -q 'connector_web_search_web_search' || o=0
grep -q 'must be a level the model accepts' docs/daily-agent.md || o=0
if [ "$o" = 1 ]; then
  ok "$t"
else
  bad "$t" "thinking='$dr_th'/'$cfg_th' tools='$(printf '%s' "$tools" | tr '\n' ' ')'"
fi

# T-42 a stage-2 budget that can finish, and an artefact that must exist.
# Measured 2026-11-29: ~20k tokens are re-sent per turn, so tokens/turns is the
# real per-turn allowance — 60k over 12 turns died at the second request.
t="T-42 stage-2 budget funds the turns, and an empty run is a failure"
o=1
_cfg_turns=$(jq -r '.agent.maxTurns // 0' config.example.json 2>/dev/null)
_cfg_tokens=$(jq -r '.agent.maxTokens // 0' config.example.json 2>/dev/null)
_dr_turns=$(grep -o "agent.maxTurns' [0-9]*" bin/daily-run.sh | awk '{print $2}' | head -1)
_dr_tokens=$(grep -o "agent.maxTokens' [0-9]*" bin/daily-run.sh | awk '{print $2}' | head -1)
[ -n "$_cfg_turns" ] && [ -n "$_cfg_tokens" ] || o=0
[ "$_cfg_turns" = "$_dr_turns" ] || o=0
[ "$_cfg_tokens" = "$_dr_tokens" ] || o=0
if [ "$_cfg_turns" -gt 0 ] && [ $(( _cfg_tokens / _cfg_turns )) -ge 20000 ]; then :; else o=0; fi
grep -q 'wrote no report' bin/daily-run.sh || o=0
grep -q 'reports/$(date +%Y-%m-%d).md' bin/daily-run.sh || o=0
grep -q 'do not narrate between steps' prompts/daily-agent.md || o=0
if [ "$o" = 1 ]; then
  ok "$t"
else
  bad "$t" "turns=$_cfg_turns/$_dr_turns tokens=$_cfg_tokens/$_dr_tokens"
fi

# T-45 the report scorer: a rubric, so "better report" is a number. Fixtures, so
# it tests the scorer and not whichever model ran last.
t="T-45 score-report.sh grades structure, coverage, facts, precision, counts"
d45=$(mktemp -d -t score45) || exit 64
cat >"$d45/checks-2026-11-29-1200.json" <<'EOJ'
{"counts": {"pass": 1, "warn": 1},
 "checks": [
   {"id": "SEC-06", "status": "warn", "value": "21", "expected": "0"},
   {"id": "HLT-01", "status": "pass", "value": "40", "expected": ">=15"}
 ]}
EOJ
cat >"$d45/good.md" <<'EOM'
# Daily check

**Verdict:** ACTION REQUIRED

Source: `reports/checks-2026-11-29-1200.json` · health score 94/100 ·
`reports/status-2026-11-29-1200.md`. Totals: 1 pass · 1 warn.

## Needs action (P0/P1)

| ID | Finding | Command |
|---|---|---|
| SEC-06 | 21 orphaned firewall rules | `sudo socketfilterfw --remove` |

## Watch (P2)

Nothing.

## Changed since the last report

Nothing.

## Unverified

None.

## Environment

Quiet.
EOM
good=$(bin/score-report.sh "$d45/good.md" "$d45/checks-2026-11-29-1200.json" --json)
o=1
[ "$(printf '%s' "$good" | jq -r '.score')" = 100 ] || o=0
# a missing section costs structure, and only structure
grep -v '^## Watch' "$d45/good.md" >"$d45/nowatch.md"
nw=$(bin/score-report.sh "$d45/nowatch.md" "$d45/checks-2026-11-29-1200.json" --json)
[ "$(printf '%s' "$nw" | jq -r '.structure')" -lt 20 ] || o=0
[ "$(printf '%s' "$nw" | jq -r '.score')" -lt 100 ] || o=0
# dropping the warn row's ID costs coverage, dropping its value costs facts
grep -v 'SEC-06' "$d45/good.md" | grep -v '^| ID ' | grep -v '^|---' >"$d45/noid.md"
echo '| SEC-06 | orphaned rules | `sudo x` |' >>"$d45/noid.md"
nc=$(bin/score-report.sh "$d45/noid.md" "$d45/checks-2026-11-29-1200.json" --json)
[ "$(printf '%s' "$nc" | jq -r '.facts')" -lt 10 ] || o=0
# an ID neither the JSON nor the spec defines is invention
printf '%s\n' 'SEC-99 is broken too.' >>"$d45/good.md"
inv=$(bin/score-report.sh "$d45/good.md" "$d45/checks-2026-11-29-1200.json" --json)
[ "$(printf '%s' "$inv" | jq -r '.invented_ids')" -ge 1 ] || o=0
[ "$(printf '%s' "$inv" | jq -r '.precision')" -lt 15 ] || o=0
# missing inputs are errors, not zero scores
bin/score-report.sh "$d45/nope.md" >/dev/null 2>&1 && o=0
rm -rf "$d45"
if [ "$o" = 1 ]; then ok "$t"; else bad "$t" "good='$(printf '%s' "$good" | jq -c '.')'"; fi

# T-11 (slow) fresh-clone smoke test in a throwaway copy: stage 1 + report + accept flow
if [ "$QUICK" = 0 ]; then
  t="T-11 fresh clone: daily-check + status-report + --accept all work"
  clone=$(mktemp -d -t mhtest) || exit 64
  # fresh-clone simulation from the working tree: tracked + untracked-but-not-ignored
  # files (git archive HEAD would miss not-yet-committed scripts like report-html.sh)
  git ls-files -co --exclude-standard | tar -cf - -T - 2>/dev/null | tar -xf - -C "$clone" 2>/dev/null
  ( cd "$clone" && bin/daily-check.sh --quiet >/dev/null 2>&1; rc1=$?
    bin/status-report.sh --no-refresh --quiet >/dev/null 2>&1; rc2=$?
    [ -f reports/latest.md ] && [ -f html/latest.html ] && [ -f html/index.html ]; rc3=$?
    bin/status-report.sh --no-refresh --accept BKP-01 "test accept" >/dev/null 2>&1; rc4=$?
    grep -q '^BKP-01' state/accepted-risks.txt 2>/dev/null; rc5=$?
    bin/status-report.sh --no-refresh --accept BKP-01 "again" >/dev/null 2>&1; rc6=$?
    json=$(ls -t "$clone"/reports/checks-*.json 2>/dev/null | head -1)
    if [ -n "$json" ]; then jq -r '.checks[].id' "$json" 2>/dev/null | sort | uniq -d | grep -q .; rc7=$?; else rc7=0; fi
    echo "$rc1 $rc2 $rc3 $rc4 $rc5 $rc6 $rc7" > "$clone/rcs" )
  rcs=$(cat "$clone/rcs" 2>/dev/null)
  rm -rf "$clone"
  # rc1 in 0..3 · rc2 in 0..3 · rc3=0 · rc4=0 · rc5=0 · rc6=64 (already accepted)
  # rc7=1: no duplicate check IDs emitted (the CFG-02 double-emit class)
  [ -n "$rcs" ] || rcs="9 9 9 9 9 9 9"
  set -- $rcs
  if [ "$1" -le 3 ] && [ "$2" -le 3 ] && [ "$3" = 0 ] && \
     [ "$4" = 0 ] && [ "$5" = 0 ] && [ "$6" = 64 ] && [ "$7" = 1 ]; then
    ok "$t"
  else bad "$t" "exit codes: $rcs (want <=3 <=3 0 0 0 64 1)"; fi
else
  printf '  SKIP  T-11 fresh clone (--quick)\n'
fi


# T-46 VUL-01 scopes the build to THIS Mac's platform code. Apple ships one build
# per Mac family for one version (27.2.1 exists as 26B131, 26B7131 and 26B8132 at
# once), so SOFA's .Latest.Build — whichever posted last — is not the build a given
# Mac receives. The old check compared against it and demanded a full OS reinstall
# from a machine that System Settings correctly called up to date. The fixture feed
# holds two releases of one major and three hardware families; the real block runs
# with stubbed sw_vers/curl/cfg/ioreg, so it stays offline and machine-agnostic.
t="T-46 VUL-01 scopes builds to the Mac's platform code"
vul=$(extract_block bin/daily-check.sh '^# VUL-01 start' '^# VUL-01 end')
if [ -z "$vul" ]; then
  bad "$t" "anchor broke: VUL-01 block not found in bin/daily-check.sh"
else
  dv46=$(mktemp -d -t vul01) || exit 64
  mkfeed46() {  # $1 = 1 when the newest release carries an exploited CVE
    jq -n --argjson x "$1" '
      {OSVersions:[{OSVersion:"Golden Gate 99",
        Latest:{ProductVersion:"9.9.9",Build:"99Z9999",ReleaseDate:"2026-11-09T00:00:00Z"},
        SecurityReleases:[
          {ProductVersion:"9.9.9",Build:"99Z9999",
           Builds:[{Build:"99Z9999",SupportedDevices:["AAA1AP"]},
                   {Build:"99Z8888",SupportedDevices:["BBB2AP"]},
                   {Build:"99Z7777",SupportedDevices:["K777AP"]}],
           CVEs:((if $x == 1 then {"CVE-9000-0001":{ActivelyExploited:true}} else {} end)
                 + {"CVE-9000-0002":{}} + {"CVE-9000-0003":{}})},
          {ProductVersion:"9.8.0",Build:"98Z0000",
           Builds:[{Build:"98Z0000",SupportedDevices:["AAA1AP","BBB2AP"]}],
           CVEs:{}}]}]}' >"$dv46/feed.$1.json"
  }
  mkfeed46 1
  mkfeed46 0
  run_vul46() (   # $1 installed version, $2 installed build, $3 platform code ("-" = read ioreg), $4 feed
    IV="$1"; IB="$2"; PLAT="$3"; FEED="$4"
    have() { return 0; }
    cfg() { printf '%s\n' "$2"; }
    sw_vers() {
      case "${1:-}" in
        -productVersion) printf '%s\n' "$IV" ;;
        -buildVersion)   printf '%s\n' "$IB" ;;
      esac
    }
    curl() { cat "$FEED"; }
    emit() { printf '%s %s|%s|%s|%s\n' "$1" "$2" "$3" "$4" "$5"; }
    unverified() { printf '%s unverified|%s|%s\n' "$1" "$2" "$3"; }
    # "-" means the seam is unset and the block must fall back to board_code().
    board_code() { if [ "$PLAT" = "-" ]; then printf 'K777AP\n'; else printf '%s\n' "$PLAT"; fi; }
    if [ "$PLAT" = "-" ]; then unset MYMAC_PLATFORM_CODE; else MYMAC_PLATFORM_CODE="$PLAT"; fi
    eval "$vul"
  )
  f1="$dv46/feed.1.json"; f0="$dv46/feed.0.json"
  r_own=$(run_vul46 9.9.9 99Z9999 AAA1AP "$f1")      # our family's build -> pass
  r_oth=$(run_vul46 9.9.9 99Z8888 BBB2AP "$f1")      # another family, its own build -> pass
  r_mix=$(run_vul46 9.9.9 99Z8888 AAA1AP "$f1")      # same version, not our build -> info
  r_ior=$(run_vul46 9.9.9 99Z7777 - "$f1")           # platform code parsed from ioreg -> pass
  r_old=$(run_vul46 9.8.0 98Z0000 AAA1AP "$f1")      # behind, exploited CVE -> fail
  r_cal=$(run_vul46 9.8.0 98Z0000 AAA1AP "$f0")      # behind, no exploited -> warn
  r_non=$(run_vul46 9.8.0 97Z7777 AAA1AP "$f1")      # build unknown to the feed -> unverified
  s_own=${r_own%%|*}; s_oth=${r_oth%%|*}; s_mix=${r_mix%%|*}
  s_ior=${r_ior%%|*}; s_old=${r_old%%|*}; s_cal=${r_cal%%|*}; s_non=${r_non%%|*}
  case "$r_old" in *"9.8.0's"*) o46=1 ;; *) o46=0 ;; esac   # names the release we are stuck on
  rm -rf "$dv46"
  if [ "$s_own" = "VUL-01 pass" ] && [ "$s_oth" = "VUL-01 pass" ] && \
     [ "$s_mix" = "VUL-01 info" ] && [ "$s_ior" = "VUL-01 pass" ] && \
     [ "$s_old" = "VUL-01 fail" ] && [ "$s_cal" = "VUL-01 warn" ] && \
     [ "$s_non" = "VUL-01 unverified" ] && [ "$o46" = 1 ]; then
    ok "$t"
  else
    bad "$t" "own='$s_own' other-family='$s_oth' (want pass/pass), ioreg='$s_ior', mixed='$s_mix' (want info), behind: exploited='$s_old' calm='$s_cal' (want fail/warn), unknown='$s_non' (want unverified), names-old-release=$o46; raw='$r_oth'"
  fi
fi

# T-47 the VUL-01 contract cannot drift back to cross-family builds: the spec row
# and the user story both have to say "scoped to this Mac's platform code", and
# neither may advertise the old "same version, different build -> warn".
t="T-47 VUL-01 spec + requirements state device-scoped builds"
spec=$(grep -c "platform code" docs/daily-agent.md || true)
reqs=$(grep -c "platform code" docs/requirements.md || true)
stale=$(grep -c "build differs" docs/requirements.md docs/daily-agent.md 2>/dev/null | awk -F: '{s+=$2} END{print s+0}')
if [ "${spec:-0}" -ge 1 ] && [ "${reqs:-0}" -ge 1 ] && [ "${stale:-1}" = 0 ]; then
  ok "$t"
else
  bad "$t" "spec mentions platform code $spec time(s), requirements $reqs; stale 'build differs' claims: ${stale:-?} (want 0)"
fi

# T-48 board_code is the one place that reads this Mac's platform code. It is a
# model-family identifier (shared by every unit of this model), and it must come
# back empty rather than invented when ioreg cannot answer.
t="T-48 board_code reads the platform code from ioreg, empty when unreadable"
bc=$(sed -n '/^board_code() {/,/^}/p' bin/lib-config.sh)
if [ -z "$bc" ]; then
  bad "$t" "board_code not found in bin/lib-config.sh"
else
  got=$( ( eval "$bc"
            ioreg() { printf '+-o J999AP  <class IOPlatformExpertDevice, id 0x100000236, registered>\n'; }
            board_code ) )
  none=$( ( eval "$bc"
             ioreg() { printf 'no platform node here\n'; }
             board_code ) )
  real=$( ( eval "$bc"; board_code ) )
  if [ "$got" = "J999AP" ] && [ -z "$none" ] && \
     printf '%s' "$real" | grep -qE '^[A-Za-z][0-9A-Za-z]*AP$'; then
    ok "$t"
  else
    bad "$t" "parsed='$got' (want J999AP), unreadable='$none' (want empty), this machine='$real'"
  fi
fi

# T-49 the report names the model AND the board, and links the public device
# database page built from the model identifier — the page that also lists the
# software Apple still offers this model. Values come from the machine; the tests
# only assert the shape, so they hold on any Mac.
t="T-49 report carries model, board and the AppleDB device link"
bin/status-report.sh --no-refresh --quiet >/dev/null 2>&1
rj=reports/latest.json; rm=reports/latest.md; rh=html/latest.html
if [ -f "$rj" ] && [ -f "$rm" ]; then
  okw=1
  jq -e '(.machine.model_identifier | test("^[A-Za-z]+[0-9]+,[0-9]+$"))
         and (.machine.board | test("^[A-Za-z][0-9A-Za-z]*AP$"))
         and (.machine.device_url | test("^https://appledb\\.dev/device/.+\\.html\\?filter=release$"))
         and (. as $m | $m.machine.device_url | test($m.machine.model_identifier))' "$rj" >/dev/null 2>&1 || okw=0
  grep -q '| machine | board |' "$rm" || okw=0
  grep -qE '^\| machine \| device \| \[AppleDB — [^]]+ ↗\]\(https://appledb\.dev/device/' "$rm" || okw=0
  if [ -f "$rh" ]; then grep -q 'href="https://appledb.dev/device/' "$rh" || okw=0; fi
  if [ "$okw" = 1 ]; then
    ok "$t"
  else
    bad "$t" "JSON machine.board/device_url missing or malformed, or the basis table lost the board/device rows"
  fi
else
  bad "$t" "bin/status-report.sh --no-refresh did not produce $rj and $rm"
fi

# T-50 the suite and its documentation use the same numbers. They drifted once:
# the scorer was documented as T-44 and labelled T-45 in the code, and four docs
# advertised the suite as "T-01…T-44" long after it had grown past that, so a
# reader could not tell a missing test from a mis-numbered one. Ranges are gone
# from the docs; this keeps the two lists identical.
t="T-50 every test number in run-tests.sh has one docs/tests.md row, and back"
parity=$(mktemp -t t50) || exit 64
cat >"$parity" <<'PYEOF'
import re, sys, pathlib
run = pathlib.Path('bin/run-tests.sh').read_text(encoding='utf-8')
doc = pathlib.Path('docs/tests.md').read_text(encoding='utf-8')
tl = re.findall(r'^\s*t=["\'](T-\d+[a-z]?)', run, re.M)
# a sub-assertion can report its own label straight to ok/bad (T-29b)
sub = re.findall(r'(?:ok|bad) "(T-\d+[a-z]?)', run)
code = sorted(set(tl) | set(sub))
rows = re.findall(r'^\| (T-\d+[a-z]?) \|', doc, re.M)
bad = []
dup_c = sorted({t for t in tl if tl.count(t) > 1})
dup_d = sorted({t for t in rows if rows.count(t) > 1})
undocumented = [t for t in code if t not in rows]
phantom = [t for t in rows if t not in code]
if dup_c: bad.append(f'labelled twice in code: {dup_c}')
if dup_d: bad.append(f'documented twice: {dup_d}')
if undocumented: bad.append(f'in code, not in docs/tests.md: {undocumented}')
if phantom: bad.append(f'in docs/tests.md, no such test: {phantom}')
print(f'code={len(code)} documented={len(rows)}; ' + ('; '.join(bad) if bad else 'parity'))
sys.exit(1 if bad else 0)
PYEOF
if python3 "$parity"; then ok "$t"; else bad "$t" "$(python3 "$parity" 2>&1 | tail -1)"; fi
rm -f "$parity"

# T-51 bench-models.sh --dry-run is the cheap half of the model table: it must
# cover every model the catalogue offers, pick a reasoning level that model
# actually lists (a level it rejects is an HTTP 400 mid-benchmark), and call
# nothing — a benchmark cannot be the thing that spends the tokens.
t="T-51 bench-models.sh dry-run covers every catalogue model and spends nothing"
ids=$(bin/models.sh ids 2>/dev/null | LC_ALL=C sort)
if [ -z "$ids" ]; then
  bad "$t" "no model catalogue (bin/models.sh ids is empty)"
else
  dry=$(bin/bench-models.sh --dry-run 2>/dev/null)
  missing=""
  for m in $ids; do
    printf '%s\n' "$dry" | grep -q "^$m	" || missing="$missing $m"
  done
  # No `case` here: bash 3.2 refuses one inside $( … | while …) with a syntax
  # error, which is a parser quirk, not a shell feature to work around twice.
  badlvl=$(printf '%s\n' "$dry" | awk -F'	' 'NR>1 && NF>=2 {print $1"|"$2}' | while IFS='|' read -r m lvl; do
      # the catalogue prints levels slash-separated ("none/low/high/max")
      lvls=" $(bin/models.sh list 2>/dev/null | awk -F'	' -v id="$m" '$1 ~ ("\\. " id "$") {print $4}' | tr '/' ' ') "
      printf '%s\n' "$lvls" | grep -qF " $lvl " || printf '%s(%s not in%s) ' "$m" "$lvl" "$lvls"
    done)
  if [ -z "$missing" ] && [ -z "$badlvl" ] && \
     printf '%s' "$dry" | grep -q -- '--max-tokens' && \
     printf '%s' "$dry" | grep -q -- '--prompt-file'; then
    ok "$t"
  else
    bad "$t" "missing models:${missing:-none} · level not offered by the model:${badlvl:-none}"
  fi
fi

# T-52 SEC-14 classifies DNS resolvers against the curated filtering table.
# Fixture files stand in for `scutil --dns` through the MYMAC_SCUTIL_DNS seam,
# so the real block runs offline and machine-agnostic. The fourteen cases pin the
# verdicts the §5 row promises: local proxy or filtering resolvers pass, a known
# non-filtering resolver warns (even mixed with a filtering one), private or
# unrecognized resolvers read info, and no nameserver at all is unverified.
t="T-52 SEC-14 resolver classification (filter pass, non-filtering warn, unverifiable info)"
sec14=$(extract_block bin/daily-check.sh '^# SEC-14 start' '^# SEC-14 end')
if [ -z "$sec14" ]; then
  bad "$t" "anchor broke: SEC-14 block not found in bin/daily-check.sh"
else
  d52=$(mktemp -d -t sec14) || exit 64
  mk14() {  # $1 = fixture name, rest = resolver IPs
    f="$d52/$1"; shift
    { echo "DNS configuration"; i=0; for ip in "$@"; do printf '  nameserver[%d] : %s\n' "$i" "$ip"; i=$((i+1)); done; } >"$f"
  }
  run_14() (  # $1 = fixture path; emit prints "SEC-14 <status>|<value>|<detail>"
    MYMAC_SCUTIL_DNS="$1"; export MYMAC_SCUTIL_DNS
    ROOT="$PWD"
    have() { command -v "$1" >/dev/null 2>&1; }
    emit() { printf '%s %s|%s|%s\n' "$1" "$2" "$3" "${5:-}"; }
    unverified() { emit "$1" "unverified" "$2 — user: $3"; }
    eval "$sec14"
  )
  mk14 a1 127.0.0.1                              # NextDNS app proxy
  mk14 a2 9.9.9.9 149.112.112.112                # Quad9 pair
  mk14 a3 45.90.28.42 45.90.30.17                # NextDNS anycast /22
  mk14 a4 8.8.8.8 8.8.4.4                        # Google: non-filtering
  mk14 a5 9.9.9.9 8.8.8.8                        # mixed: non-filtering wins
  mk14 a6 9.9.9.9 fd00::1                        # filtering + router (ULA): partial
  mk14 a7 fd00::1 1.0.0.1                        # router (ULA) + plain Cloudflare
  mk14 a8                                       # no nameserver at all
  mk14 a9 76.76.2.1                             # ControlD block-malware variant
  mk14 a10 208.67.222.2                          # OpenDNS Sandbox: non-filtering
  mk14 a11 77.88.8.8 77.88.8.1                   # Yandex Basic: non-filtering
  mk14 a12 77.88.8.88                           # Yandex Safe: filtering
  mk14 a13 193.110.81.0 185.253.5.0              # dns0.eu default: filtering
  mk14 a14 86.54.11.1                           # DNS4EU Protective: filtering
  bad52=""
  for pair in a1:pass a2:pass a3:pass a4:warn a5:warn a6:info a7:warn \
              a8:unverified a9:pass a10:warn a11:warn a12:pass a13:pass a14:pass; do
    fx=${pair%%:*}; want=${pair##*:}
    got=$(run_14 "$d52/$fx"); got=${got%%|*}; got=${got#SEC-14 }
    [ "$got" = "$want" ] || bad52="$bad52 $fx='$got'(want $want)"
  done
  rm -rf "$d52"
  if [ -z "$bad52" ]; then
    ok "$t"
  else
    bad "$t" "misclassified:$bad52"
  fi
fi

# T-53 SEC-14's provider data and its document list the same resolvers. The
# table is contributor-maintained YAML (dns-providers.yaml), so nobody has to
# read a case statement to audit it — and nobody can edit one half and forget
# the other. This loads the YAML through the same strict parser the check uses
# (bin/dns-classify.py's load_table — a malformed table fails here too), then
# fails on any address, anycast or DoH endpoint one side has and the other lacks.
t="T-53 dns-providers.yaml and docs/dns-providers.md list the same resolvers"
sync53=$(mktemp -t t53) || exit 64
cat >"$sync53" <<'PYEOF'
import importlib.util, re, sys, pathlib
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location('dnsclassify', 'bin/dns-classify.py')
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
yaml_text = pathlib.Path('dns-providers.yaml').read_text(encoding='utf-8')
table = mod.load_table('dns-providers.yaml')
doc = pathlib.Path('docs/dns-providers.md').read_text(encoding='utf-8')

def ips_from(text):
    out = set()
    for tok in re.findall(r'[0-9A-Fa-f:.]+', text):
        if ('.' in tok or '::' in tok) and any(c.isdigit() for c in tok):
            out.add(tok)
    return out

# yaml side: exact addresses per entry (anycast4 is asserted by substring)
yaml_ips = set()
yaml_doh = []
for sec in ('filtering', 'nonfiltering', 'local'):
    for e in table[sec]:
        for k in ('ipv4', 'ipv6'):
            for ip in e.get(k, []):
                yaml_ips.add(ip)
        if e.get('doh'):
            yaml_doh.append(e['doh'])

# doc side: only backticked spans, and a span that is itself a URL (DoH
# endpoints) carries no classifier address
doc_ips = set()
for span in re.findall(r'`([^`]+)`', doc):
    if span.startswith('http'):
        continue
    doc_ips |= ips_from(span)

# drop the spaces the two halves represent differently: private ranges are
# prose in the doc; the NextDNS anycast is a CIDR in the yaml, a /22 note in
# the doc — both asserted by substring below
drop = re.compile(r'^(10\.|192\.168\.|172\.|169\.254\.|fe80:|fd[0-9a-f]|45\.90\.)')
yaml_ips = {t for t in yaml_ips if not drop.match(t)}
doc_ips = {t for t in doc_ips if not drop.match(t)}
bad = []
if yaml_ips - doc_ips: bad.append(f'in yaml, not in doc: {sorted(yaml_ips - doc_ips)}')
if doc_ips - yaml_ips: bad.append(f'in doc, not in yaml: {sorted(doc_ips - yaml_ips)}')
if '45.90.28.0/22' not in yaml_text: bad.append('yaml lost the NextDNS anycast 45.90.28.0/22')
if '45.90.28.0/22' not in doc: bad.append('doc lost the NextDNS anycast 45.90.28.0/22')
for url in yaml_doh:
    if url not in doc: bad.append(f'doc lost the DoH endpoint {url}')
print('; '.join(bad) if bad else 'in sync')
sys.exit(1 if bad else 0)
PYEOF
if python3 "$sync53"; then ok "$t"; else bad "$t" "$(python3 "$sync53" 2>&1 | tail -1)"; fi

echo
echo "run-tests: $pass passed, $fail failed$( [ $fail -gt 0 ] && printf ' — %s' "${failed_names[*]}" )"
[ "$fail" = 0 ]
