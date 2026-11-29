#!/bin/bash
# run.command — double-clickable launcher for this project's scripts.
#
# Finder: double-click it. Shell: pass an action instead of using the menu.
#   ./run.command status    # security, backup, performance + health score (~20 s)
#   ./run.command fast      # same report from the last JSON, nothing is measured
#   ./run.command report    # newest agent report, runs nothing
#   ./run.command vibe      # Vibe session: the fresh report + the improve-mac-health skill
#   ./run.command accept    # record a risk as accepted (state/accepted-risks.txt)
#   ./run.command theme     # palette for every page: l (light) / d (dark) / a (auto)
#   ./run.command folder    # open reports/ (the .md and .json) in Finder
#   ./run.command site      # open html/index.html — one page linking every report and doc
#   ./run.command help      # open the README (install, menu, configuration, retention)
#   ./run.command check     # raw stage 1, every check printed
#   ./run.command full      # stage 1 + stage 2 (Vibe agent), unattended, token-bounded
#   ./run.command notify    # one test notification
#   ./run.command install   # requirements check / first-run setup
#   ./run.command prune     # GFS rotation of reports/ now (daily, weekly, monthly; yearly kept forever)
#   ./run.command tests     # regression suite (bin/run-tests.sh)
#   ./run.command checks    # regenerate docs/checks.md from the spec
#   ./run.command config    # print the effective configuration (env > config.json > defaults)
#   ./run.command vibe      # fresh report, then an interactive Vibe session primed with it
#   ./run.command release   # release preflight (owner-gated; --propose / --execute are yours)
#   ./run.command menu      # force the menu even without a TTY
#
# Nothing here needs sudo. `status`, `fast`, `check`, `report` and `folder` only read the
# machine and write under reports/ and logs/. `accept` writes one line of state. `vibe`
# opens an interactive session in this folder (trusted for this invocation) seeded with
# the fresh report. `full` is unattended: stage 2 spends network and tokens, bounded by
# bin/daily-run.sh (15 turns, 400k tokens, 900 s, four tools). See docs/daily-agent.md §12.
#
# bash 3.2 compatible on purpose — /bin/bash is 3.2.57 on macOS.

set -uo pipefail

cd "$(dirname "$0")" || exit 1

BIN="bin"
LOG="logs/daily-run.log"

# One config loader for the whole repo: the menu must print the values a run will
# actually use (env > config.json > default), not its own copies of them.
source "$BIN/lib-config.sh"

hr() { printf '%s\n' "────────────────────────────────────────────────────────────"; }

usage() {
  echo "usage: $(basename "$0") [status|fast|report|accept|theme|folder|site|help|check|full|notify|install|prune|tests|checks|config|vibe|release|menu]" >&2
  echo "  with no argument, and a TTY, it opens the menu" >&2
}

# open_page PATH — show a page in the browser. With no TTY, or MYMAC_NO_OPEN=1, it
# prints the path instead, so scripts and the test suite never launch a browser.
open_page() {
  local page="${1:-}"
  [ -n "$page" ] && [ -f "$page" ] || { echo "  no page at ${page:-?}" >&2; return 3; }
  if [ "${MYMAC_NO_OPEN:-0}" = 1 ] || [ ! -t 0 ]; then
    echo "$page"
    return 0
  fi
  open "$page" 2>/dev/null || { echo "  open $page yourself" >&2; return 3; }
  echo "  ▸ opened $page"
}

pause() {
  printf '\nEnter to return to the menu… '
  read -r _ || true
}

require() {                       # require <path> — refuse to run a missing script
  if [ ! -x "$1" ]; then
    echo "ERROR: $1 is missing or not executable." >&2
    echo "       Restore it with: chmod +x \"$1\"" >&2
    return 1
  fi
}

explain_rc() {                    # explain_rc <exit code> — the §0 contract
  case "$1" in
    0) echo "  → exit 0: all green." ;;
    1) echo "  → exit 1: warnings (P2), nothing urgent." ;;
    2) echo "  → exit 2: failures (P0/P1), see above." ;;
    3) echo "  → exit 3: the checks themselves could not run." ;;
    *) echo "  → exit $1." ;;
  esac
}

# ---------------------------------------------------------------- actions
run_status() {            # $1 = "open" → show html/latest.html afterwards
  local rc
  require "$BIN/status-report.sh" || return 3
  "$BIN/status-report.sh"
  rc=$?
  [ "${1:-}" = open ] && open_page html/latest.html
  return "$rc"
}

run_fast() {              # $1 = "open" → show html/latest.html afterwards
  local rc
  require "$BIN/status-report.sh" || return 3
  "$BIN/status-report.sh" --no-refresh
  rc=$?
  [ "${1:-}" = open ] && open_page html/latest.html
  return "$rc"
}

run_check() {
  local rc                   # declare BEFORE the command: `local rc` would reset $?
  require "$BIN/daily-check.sh" || return 3
  echo "▶ Stage 1 — deterministic health checks (read-only, ~20 s)"
  hr
  "$BIN/daily-check.sh"
  rc=$?
  hr
  explain_rc "$rc"
  echo "  report: $(ls -t reports/checks-*.json 2>/dev/null | head -1)"
  return "$rc"
}

# Ask which model the unattended analysis should use, from the build's own
# catalogue (bin/models.sh list). Enter keeps the current one; a blank catalogue
# says so instead of inventing a name. Sets PICKED_MODEL (empty = keep current).
# (d)aily / (w)eekly / (m)onthly / (o)ff -> the word, or the fallback on Enter
period_choice() {
  case "${1:-}" in
    d|D|daily)   echo daily ;;
    w|W|weekly)  echo weekly ;;
    m|M|monthly) echo monthly ;;
    o|O|off|n|N) echo off ;;
    *)           echo "$2" ;;
  esac
}

pick_model() {
  local ids current n pick i
  PICKED_MODEL=""
  ids=$(bin/models.sh ids 2>/dev/null)
  current=$(bin/models.sh current 2>/dev/null)
  if [ -z "$ids" ]; then
    echo "  no model catalogue found — keeping ${current:-deepseek-v4-1-flash-1017}"
    return 0
  fi
  echo "  Models this build offers (the analysis spends tokens on any of them):"
  i=1
  for n in $ids; do
    if [ "$n" = "$current" ]; then
      printf '   %2d) %s   <- current\n' "$i" "$n"
    else
      printf '   %2d) %s\n' "$i" "$n"
    fi
    i=$((i + 1))
  done
  printf '  Model [Enter keeps %s]: ' "${current:-the current one}"
  read -r pick || return 0
  case "$pick" in
    ""|*[!0-9]*) return 0 ;;
  esac
  n=$(printf '%s\n' $ids | sed -n "${pick}p")
  [ -n "$n" ] || { echo "  no such number — keeping the current model"; return 0; }
  # Probe before accepting: the CLI catalogue can list a model the API refuses.
  # Verified 2026-11-29 — one catalogue entry answered "Unknown model" while the
  # catalogue advertised it, and the old code saved it with a warning anyway.
  if bin/models.sh check "$n"; then
    PICKED_MODEL="$n"
    echo "  picked $n (probe ok)"
  else
    echo "  $n is advertised by the CLI catalogue but did not answer — not saving it."
    echo "  Run ./run.command models again and pick another."
  fi
}

run_schedule() {          # $1 = optional: status | remove
  require "$BIN/schedule.sh" || return 3
  case "${1:-}" in
    status) "$BIN/schedule.sh" status ; return $? ;;
    remove) "$BIN/schedule.sh" remove ; return $? ;;
  esac
  hr
  "$BIN/schedule.sh" status
  hr
  echo "  Change it — Enter keeps the current value."
  local _c _a ap args=""
  printf '  Checks — (d)aily / (w)eekly / (m)onthly / (o)ff [keep]: '
  read -r _c || return 0
  printf '  Vibe analysis — (o)ff / (w)eekly / (m)onthly / (d)aily [keep]: '
  read -r _a || return 0
  if [ -z "$_c" ] && [ -z "$_a" ]; then
    # nothing changed: still let the owner change the model, which is the one
    # knob that decides the cost of every future run
    if [ "$(cfg '.schedule.agent' off)" != "off" ]; then
      pick_model
      if [ -n "${PICKED_MODEL:-}" ]; then
        jq --arg m "$PICKED_MODEL" '.agent = ((.agent // {}) + {model: $m})' \
          config.json >config.json.tmp && mv config.json.tmp config.json &&
          echo "  config.json: agent.model = $PICKED_MODEL"
      else
        echo "  nothing changed."
      fi
    else
      echo "  nothing changed."
    fi
    return 0
  fi
  ap=$(period_choice "${_a:-off}" "")
  if [ -n "$_a" ] && [ "$ap" != "off" ]; then
    pick_model
    [ -n "${PICKED_MODEL:-}" ] && args="$args --model $PICKED_MODEL"
  fi
  [ -n "$_c" ] && args="$args --checks $(period_choice "$_c" daily)"
  [ -n "$_a" ] && args="$args --agent $ap"
  # shellcheck disable=SC2086
  "$BIN/schedule.sh" install $args
}

# `./run.command models` — see the catalogue, change the stage-2 model.
run_models() {
  require "$BIN/models.sh" || return 3
  echo "  stage-2 model now: $(cfg '.agent.model' 'deepseek-v4-1-flash-1017')"
  echo "  this build offers:"
  "$BIN/models.sh" list | sed 's/^/  /'
  [ -t 0 ] || return 0
  pick_model
  if [ -n "${PICKED_MODEL:-}" ]; then
    jq --arg m "$PICKED_MODEL" '.agent = ((.agent // {}) + {model: $m})' \
      config.json >config.json.tmp && mv config.json.tmp config.json &&
      echo "  config.json: agent.model = $PICKED_MODEL"
  else
    echo "  unchanged."
  fi
}

# Offer to keep doing this on its own. The user asked for the choice to sit at
# the end of a full run: they have just seen what it produces, which is the only
# moment the question is fair.
ask_schedule() {
  local _c _a ap
  [ -t 0 ] || return 0
  echo
  echo "  Two cadences: the checks are free, the Vibe analysis costs tokens."
  printf '  Checks — (d)aily / (w)eekly / (m)onthly / (o)ff [daily]: '
  read -r _c || return 0
  printf '  Vibe analysis — (o)ff / (w)eekly / (m)onthly / (d)aily [off]: '
  read -r _a || return 0
  _c=$(period_choice "$_c" daily)
  ap=$(period_choice "$_a" off)
  if [ "$ap" != "off" ]; then
    pick_model
    if [ -n "${PICKED_MODEL:-}" ]; then
      "$BIN/schedule.sh" install --checks "$_c" --agent "$ap" --model "$PICKED_MODEL"
      return $?
    fi
  fi
  "$BIN/schedule.sh" install --checks "$_c" --agent "$ap"
}

run_full() {
  local rc
  require "$BIN/daily-run.sh" || return 3
  echo "▶ Stage 1 + stage 2 — bin/daily-run.sh"
  echo "  Stage 2 is the Vibe agent: network, API credits, up to ~15 min, no output on"
  echo "  screen — everything goes to $LOG and is shown at the end."
  echo "  Budget: $(cfg '.agent.maxTurns' 15) turns · $(cfg '.agent.maxTokens' 400000) tokens · model $(cfg '.agent.model' 'deepseek-v4-1-flash-1017') · thinking $(cfg '.agent.thinking' 'off')"
  hr
  "$BIN/daily-run.sh"
  rc=$?
  hr
  explain_full "$rc"
  if [ -f "$LOG" ]; then
    echo "  last lines of $LOG:"
    tail -n 12 "$LOG" | sed 's/^/    /'
  fi
  [ "$rc" -eq 0 ] && ask_schedule
  return "$rc"
}

# What a `full` exit code actually means: state/last-run.json is written by
# bin/daily-run.sh and says whether the run completed, so the machine's health and
# the agent's health are never confused again.
explain_full() {
  local st
  st=$(jq -r '.status // "unknown"' state/last-run.json 2>/dev/null || echo unknown)
  case "$1" in
    0) echo "  → exit 0: checks green and the analysis finished." ;;
    1) echo "  → exit 1: warnings (P2) in the checks — the analysis still ran." ;;
    2)
      if [ "$st" = "failed" ]; then
        echo "  → exit 2: the analysis did NOT finish (see the log lines below)."
        echo "    The checks themselves ran; this is the agent, not your Mac."
      else
        echo "  → exit 2: failures (P0/P1) in the checks, see above."
      fi ;;
    3) echo "  → exit 3: the checks themselves could not run." ;;
    *) echo "  → exit $1." ;;
  esac
}

run_vibe() {               # $1 = "open" → show the page before the session too
  local md rc skill
  require "$BIN/status-report.sh" || return 3
  if ! command -v vibe >/dev/null 2>&1; then
    echo "ERROR: vibe is not on PATH." >&2
    return 3
  fi

  echo "▶ Improving this Mac with Vibe"
  echo "  the report is rebuilt first (read-only, ~20 s), then Vibe opens here holding"
  echo "  two things: the report and the improve-mac-health skill."
  echo "  /exit or Ctrl+D comes back to this menu."
  hr
  # MYMAC_VIBE_NO_REFRESH=1 reuses the last run's JSON (tests and quick replays)
  if [ "${MYMAC_VIBE_NO_REFRESH:-0}" = 1 ]; then
    md=$("$BIN/status-report.sh" --quiet --no-refresh) || true
  else
    md=$("$BIN/status-report.sh" --quiet) || true
  fi
  md=${md%% *}
  if [ -z "$md" ] || [ ! -f "$md" ]; then
    echo "ERROR: could not generate the status report." >&2
    return 3
  fi
  echo "  state: $md"
  skill=".vibe/skills/improve-mac-health/SKILL.md"
  if [ -f "$skill" ]; then
    echo "  skill: $skill"
  else
    echo "  skill: missing — the session will work from the report alone."
    skill=""
  fi
  [ "${1:-}" = open ] && open_page html/latest.html
  echo

  # --workdir pins the session to this repo (its .vibe/skills/ is where the skill
  # lives); --trust skips the per-folder trust prompt for this run only. The report
  # path is relative and space-free, so the @-mention parses as one token even
  # though the repo path contains a space.
  if [ -n "$skill" ]; then
    vibe --workdir "$PWD" --trust \
      "Current state of this machine is in @$md. Load the improve-mac-health skill ($skill) and follow it: read the report, give me a short ordered plan — what you can do now, what needs sudo from me, what to leave alone — then do the safe unprivileged parts with me. Change nothing without asking."
  else
    vibe --workdir "$PWD" --trust \
      "Current state of this machine is in @$md. Read it and tell me: what is priority this week, what can I close in 10 minutes, and what needs sudo from me. Change nothing without asking."
  fi
  rc=$?
  hr
  echo "  Vibe exited ($rc)."
  return "$rc"
}

run_accept() {
  local id reason rc
  require "$BIN/status-report.sh" || return 3
  echo "▶ Accept a risk — it stays a finding, it just leaves the action list"
  echo "  Current non-green checks:"
  "$BIN/status-report.sh" --no-refresh --quiet >/dev/null 2>&1 || true
  jq -r '.checks[] | select(.status=="fail" or .status=="warn") | "  \(.id)  \(.value)"' \
    "$(ls -t reports/checks-*.json 2>/dev/null | head -1)" 2>/dev/null | sed -n '1,12p'
  hr
  printf '  Check ID to accept (empty to cancel): '
  read -r id || return 0
  [ -z "$id" ] && { echo "  cancelled."; return 0; }
  printf '  Why (one line, recorded verbatim): '
  read -r reason || return 0
  "$BIN/status-report.sh" --accept "$id" "${reason:-no reason given}"
  rc=$?
  return "$rc"
}

run_config() {
  local rc
  require "$BIN/effective-config.sh" || return 3
  "$BIN/effective-config.sh"
  rc=$?
  return "$rc"
}

run_checks() {
  local rc
  require "$BIN/list-checks.sh" || return 3
  echo "▶ Regenerating docs/checks.md from docs/daily-agent.md §5 (with ID cross-check)"
  "$BIN/list-checks.sh"
  rc=$?
  [ "$rc" = 0 ] && echo "  → docs/checks.md is up to date."
  return "$rc"
}

run_install() {
  local rc
  require "install.sh" || return 3
  echo "▶ Requirements check + first-run setup (install.sh — safe, repo-local)"
  ./install.sh --check
  rc=$?
  [ "$rc" = 0 ] && echo "  → requirements met. Full setup (local/, config.json): ./install.sh"
  return "$rc"
}

run_theme() {
  require "bin/theme.sh" || return 3
  local t="${1:-}"
  case "$t" in
    ''|a|A|auto|AUTO) t=auto ;;
    l|L|light|LIGHT)  t=light ;;
    d|D|dark|DARK)    t=dark ;;
    *) echo "  theme: pick l, d or a (or leave empty for auto)" >&2; return 64 ;;
  esac
  echo "▶ Theme → $t (every page in html/ is re-rendered and the choice is saved)"
  bin/theme.sh "$t"
}

run_tests() {
  local rc
  require "$BIN/run-tests.sh" || return 3
  echo "▶ Regression tests (read-only / temp clones only — see docs/tests.md)"
  "$BIN/run-tests.sh" ${1:-}
  rc=$?
  [ "$rc" = 0 ] && echo "  → all green." || echo "  → failures above."
  return "$rc"
}

run_site() {
  if [ ! -f html/index.html ]; then
    require "$BIN/build-html.sh" || return 3
    "$BIN/build-html.sh" --quiet >/dev/null 2>&1 || true
  fi
  if [ -f html/index.html ]; then
    echo "▶ Opening html/index.html — the README, the docs, the newest report"
    open html/index.html 2>/dev/null || { echo "  open html/index.html yourself" >&2; return 3; }
    return 0
  fi
  echo "  no html/ yet — run option 7 (help) or ./run.command status first" >&2
  return 3
}

run_help() {
  local rc
  require "$BIN/help.sh" || return 3
  echo "▶ Help — the README, in detail (install, menu, configuration, retention)"
  echo "  every page, including this README and the newest report: html/index.html"
  "$BIN/help.sh"
  rc=$?
  return "$rc"
}

run_prune() {
  local rc
  require "$BIN/retention.sh" || return 3
  echo "▶ GFS rotation of reports/ and html/ — daily 14 · weekly 8 · monthly 12 ·"
  echo "  every year kept forever. latest.*, index.html and the doc pages are never touched."
  "$BIN/retention.sh"
  rc=$?
  return "$rc"
}

run_release() {
  local rc
  require "$BIN/release.sh" || return 3
  echo "▶ Release preflight (read-only). The owner runs the release itself:"
  echo "  bin/release.sh --propose vX.Y.Z   then   bin/release.sh --execute vX.Y.Z"
  hr
  "$BIN/release.sh" --preflight
  rc=$?
  return "$rc"
}

run_notify() {
  local rc
  require "$BIN/notify.sh" || return 3
  echo "▶ Test notification"
  "$BIN/notify.sh" "Mac health agent" "Test from run.command — $(date '+%H:%M')"
  rc=$?
  if [ "$rc" -eq 0 ]; then
    echo "  → sent (Notification Centre keeps a copy)."
  else
    echo "  → notify.sh failed with exit $rc."
  fi
  return "$rc"
}

run_report() {            # $1 = "open" → show the agent report page afterwards
  local json md page
  json=$(ls -t reports/checks-*.json 2>/dev/null | head -1)
  md=$(ls -t reports/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].md 2>/dev/null | head -1)

  echo "▶ Latest agent report"
  hr
  if [ -z "$json" ]; then
    echo "  No checks yet. Run option 1."
  else
    echo "  $json"
    jq -r '"  generated \(.generatedAt) · pass=\(.counts.pass//0) warn=\(.counts.warn//0) fail=\(.counts.fail//0) unverified=\(.counts.unverified//0) info=\(.counts.info//0)"' "$json" 2>/dev/null
    jq -r '.checks[] | select(.status=="fail" or .status=="warn")
           | "  \(.status|ascii_upcase)  \(.id)  \(.value) (expected \(.expected)) — \(.detail)"' "$json" 2>/dev/null \
      | cut -c1-150 | sed -n '1,20p'
  fi
  hr
  if [ -z "$md" ]; then
    echo "  No agent report (stage 2) yet — only stage 1 has run."
  else
    [ -f html/latest.html ] && echo "  latest status page: html/latest.html (also reports/latest.md)"
    echo "  $md — first 30 lines:"
    sed -n '1,30p' "$md" | sed 's/^/  /'
    echo "  …rest: less \"$md\"   ·   open html/index.html for every page"
  fi
  if [ "${1:-}" = open ]; then
    page="html/agent-$(basename "${md%.md}" 2>/dev/null).html"
    [ -f "$page" ] || page=html/latest.html
    [ -f "$page" ] || { [ -x bin/build-html.sh ] && bin/build-html.sh --quiet >/dev/null 2>&1; }
    open_page "$page"
  fi
}

# ---------------------------------------------------------------- menu
main_menu() {
  local choice
  while true; do
    clear 2>/dev/null || true
    # What is installed, at a glance: the launchd job, both cadences, the model
    # that spends the tokens, and when the machine was last looked at. Read from
    # schedule.sh + state/last-run.json so the menu cannot drift from them.
    local _sched _schecks _sagent _sloaded _sstate _sagent_lbl _slast _sstamp _smodel
    _sched=$(bash "$BIN/schedule.sh" status 2>/dev/null || true)
    _schecks=$(printf '%s\n' "$_sched" | awk '/^checks +/{print $2}')
    _sagent=$(printf '%s\n' "$_sched" | awk '/^agent +/{print $2}')
    _sloaded=$(printf '%s\n' "$_sched" | awk '/^loaded +/{print $2}')
    [ -n "$_schecks" ] || _schecks=daily
    [ -n "$_sagent" ] || _sagent=off
    if [ "$_sagent" = "off" ]; then _sagent_lbl="off (free)"
    else _sagent_lbl="$_sagent (tokens)"; fi
    if [ "$_sloaded" = "yes" ]; then _sstate="installed"; else _sstate="NOT installed"; fi
    _smodel=$(cfg '.agent.model' 'deepseek-v4-1-flash-1017')
    _sstamp=$(jq -r '.at // "never"' state/last-run.json 2>/dev/null || echo never)
    _slast=$(jq -r '.status // ""' state/last-run.json 2>/dev/null || true)
    hr
    echo "  macOS health agent — launcher    $(date '+%Y-%m-%d %H:%M')"
    echo "  launchd job: $_sstate · checks $_schecks (free) · analysis $_sagent_lbl"
    echo "  model: $_smodel · last run: $_sstamp${_slast:+ ($_slast)}"
    hr
    echo "  EVERYDAY — what you need on a normal day"
    echo "   1) Machine status — checks, then the report opens in your browser (~20 s)"
    echo "   2) Same report from the last run, opens in your browser (instant)"
    echo "   3) Latest agent report, opens in your browser (instant)"
    echo "   4) Fix this Mac with Vibe — report + the improve-mac-health skill"
    echo "   5) Accept a risk (recorded, leaves the action list)"
    echo "   6) Report theme: light / dark / auto"
    echo "   7) Open the HTML index — one page linking every report and doc"
    echo "   8) Help — read the README: install, menu, configuration, retention"
    echo
    echo "  ADMIN — machine maintenance"
    echo "   9) Raw health checks, every check printed (~30 s, free)"
    echo "  10) Checks + Vibe analysis now (~5 min, costs tokens)"
    echo "  11) Test notification"
    echo "  12) Requirements check — tools and first-run setup (install.sh, not the schedule)"
    echo "  13) Prune old reports now (GFS: daily/weekly/monthly, yearly kept forever)"
    echo "  14) Schedule it — checks $_schecks (free) · analysis $_sagent_lbl · $_sstate"
    echo
    echo "  DEVELOPER — working on the agent itself"
    echo "  15) Regression tests (read-only / temp clones, ~30 s)"
    echo "  16) Regenerate docs/checks.md from the spec"
    echo "  17) Effective configuration (env > config.json > defaults)"
    echo "  18) Release preflight (read-only; --propose/--execute are owner actions)"
    echo "   q) Quit"
    hr
    printf '  Choice: '
    read -r choice || break
    case "$choice" in
      1) run_status open ;;
      2) run_fast open ;;
      3) run_report open ;;
      4) run_vibe open ;;
      5) run_accept ;;
      6) printf '  theme (l=light, d=dark, a=auto) [auto]: '; read -r _t; run_theme "$_t" ;;
      7) run_site ;;
      8) run_help ;;
      9) run_check ;;
      10) run_full ;;
      11) run_notify ;;
      12) run_install ;;
      13) run_prune ;;
      14) run_schedule ;;
      15) run_tests ;;
      16) run_checks ;;
      17) run_config ;;
      18) run_release ;;
      q|Q|"") break ;;
      *) echo "  Invalid option." ;;
    esac
    pause
  done
}

# A fresh clone has no local/ — say so once, at the top of the menu.
if [ ! -d local ]; then
  echo "note: local/ is missing — copy local.example/ to local/ (gitignored, machine data)." >&2
fi

case "${1:-}" in
  status)         shift; run_status "${1:-}"; exit $? ;;
  fast)           shift; run_fast   "${1:-}"; exit $? ;;
  check)          run_check;  exit $? ;;
  full)           run_full;   exit $? ;;
  vibe)           shift; run_vibe "${1:-}"; exit $? ;;
  accept)         run_accept; exit $? ;;
  notify)         run_notify; exit $? ;;
  report)         shift; run_report "${1:-}"; exit 0 ;;
  folder)         open reports 2>/dev/null || { echo "no reports/ yet" >&2; exit 1; } ;;
  config)         run_config; exit $? ;;
  checks)         run_checks; exit $? ;;
  tests)          run_tests; exit $? ;;
  install)        run_install; exit $? ;;
  theme)          shift
                  if [ -n "${1:-}" ]; then run_theme "$1"; else bin/theme.sh; fi
                  exit $? ;;
  help)           run_help; exit $? ;;
  prune)          run_prune; exit $? ;;
  schedule)       shift; run_schedule "${1:-}"; exit $? ;;
  models)         run_models; exit $? ;;
  release)        run_release; exit $? ;;
  menu)           main_menu ;;
  "")             if [ -t 0 ]; then main_menu; else usage; exit 64; fi ;;
  -h|--help|help) usage; exit 0 ;;
  *)              usage; exit 64 ;;
esac
