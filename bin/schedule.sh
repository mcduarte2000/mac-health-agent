#!/bin/bash
# schedule.sh — the launchd job that makes the daily/weekly/monthly promise real.
#
# Design (docs/daily-agent.md §12): launchd fires this wrapper **every hour**, and
# the wrapper asks `bin/schedule.sh due` whether the chosen period is already
# covered. One job, hourly, is the only shape that survives a machine that is off
# or asleep at the "right" time: a calendar job at 08:00 simply never runs on a
# day you are powered down at 08:00, while an hourly tick catches up within the
# hour the moment you are back on.
#
# The period lives in config.json (`schedule.period`: daily|weekly|monthly) and
# `schedule.hour` is the earliest hour it may start. `state/last-run.json` is
# written by bin/daily-run.sh, so a manual run also satisfies the day.
#
# Usage:
#   bin/schedule.sh status
#   bin/schedule.sh due                      # exit 0 = run now, 1 = not due
#   bin/schedule.sh install --daily|--weekly|--monthly [--hour N] [--dry-run]
#   bin/schedule.sh remove
#
# Exit: 0 ok / due, 1 not due, 3 could not read or write.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/bin/lib-config.sh"
LABEL="local.mymac.health"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LAST="${MYMAC_LAST_RUN:-$ROOT/state/last-run.json}"

period() { cfg '.schedule.period' daily; }

field() {                     # field <jq path> — one value from the last run
  [ -f "$LAST" ] || { printf ''; return 0; }
  jq -r "${1} // \"\"" "$LAST" 2>/dev/null || printf ''
}

# ------------------------------------------------------------------ due
# Prints the reason and exits 0 when a run is owed, 1 when it is not. Both the
# period and the quiet-hour gate are read from config so there is one truth.
cmd_due() {
  local p hour now_hour today week month key status
  p=$(period)
  case "$p" in
    daily|weekly|monthly) : ;;
    *) echo "schedule: unknown period '$p' (want daily|weekly|monthly)" >&2
       return 3 ;;
  esac
  hour=$(cfg '.schedule.hour' 8)
  now_hour=${MYMAC_NOW_HOUR:-$(date +%H)}
  now_hour=$((10#${now_hour}))
  if [ "${MYMAC_SCHEDULE_FORCE:-0}" != "1" ] &&
     [ "$now_hour" -lt "$((10#${hour}))" ]; then
    echo "not due: quiet until $(printf '%02d' "$((10#${hour}))"):00"
    return 1
  fi
  if [ ! -f "$LAST" ]; then
    echo "due: nothing recorded in state/last-run.json (first run)"
    return 0
  fi
  status=$(field '.status')
  case "$status" in
    failed|unknown|"")
      echo "due: the last run did not complete (status '${status:-none}')"
      return 0 ;;
  esac
  today=$(date +%Y-%m-%d)
  week=$(date +%G-W%V)
  month=$(date +%Y-%m)
  case "$p" in
    daily)
      key=$(field '.date')
      [ "$key" = "$today" ] &&
        { echo "not due: already ran today ($key)"; return 1; } ;;
    weekly)
      key=$(field '.week')
      [ "$key" = "$week" ] &&
        { echo "not due: already ran this week ($key)"; return 1; } ;;
    monthly)
      key=$(field '.month')
      [ "$key" = "$month" ] &&
        { echo "not due: already ran this month ($key)"; return 1; } ;;
  esac
  echo "due: $p run pending (last ${key:-never})"
  return 0
}

# ------------------------------------------------------------------ plist
# StartInterval 3600 = hourly tick; RunAtLoad false so a login does not spend
# stage-2 tokens; the due check inside the wrapper is what limits real runs.
write_plist() {               # write_plist <dest>
  cat >"$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$ROOT/bin/scheduled-run.sh</string>
  </array>
  <key>StartInterval</key>
  <integer>3600</integer>
  <key>RunAtLoad</key>
  <false/>
  <key>ProcessType</key>
  <string>Background</string>
  <key>StandardOutPath</key>
  <string>$ROOT/logs/scheduled.log</string>
  <key>StandardErrorPath</key>
  <string>$ROOT/logs/scheduled.log</string>
</dict>
</plist>
PLIST
}

cmd_install() {
  local p="" hour="" dry=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --daily)   p=daily; shift ;;
      --weekly)  p=weekly; shift ;;
      --monthly) p=monthly; shift ;;
      --hour)    hour="${2:-}"; shift 2 ;;
      --dry-run) dry=1; shift ;;
      *) echo "schedule: unknown option $1" >&2; return 64 ;;
    esac
  done
  [ -n "$p" ] || { echo "schedule: pick one of --daily --weekly --monthly" >&2
                   return 64; }
  [ -n "$hour" ] || hour=$(cfg '.schedule.hour' 8)

  if [ "$dry" = 1 ]; then
    # Nothing outside a temp file: a dry run must not create ~/Library/LaunchAgents.
    local tmppl
    tmppl=$(mktemp -t plist) || return 3
    write_plist "$tmppl" || { rm -f "$tmppl"; return 3; }
    echo "# would install $PLIST (period $p, earliest hour $hour)"
    cat "$tmppl"
    rm -f "$tmppl"
    return 0
  fi
  mkdir -p "$HOME/Library/LaunchAgents" || return 3
  write_plist "$PLIST" || return 3

  # Record the choice where every other reader looks for it.
  if [ -f "$CFG_FILE" ]; then
    jq --arg p "$p" --argjson h "$((10#${hour}))" \
      '.schedule = ((.schedule // {}) + {period: $p, hour: $h})' \
      "$CFG_FILE" >"$CFG_FILE.tmp" && mv "$CFG_FILE.tmp" "$CFG_FILE" ||
      { echo "schedule: could not update $CFG_FILE" >&2; return 3; }
  fi

  launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
  if launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null; then
    echo "installed: $LABEL (period $p, hourly tick from ${hour}:00)"
    echo "  the first run happens within the hour; test now with:"
    echo "  launchctl kickstart -p gui/$(id -u)/$LABEL"
  else
    echo "schedule: plist written to $PLIST but launchctl could not load it" >&2
    echo "  load it by hand: launchctl bootstrap gui/$(id -u) $PLIST" >&2
    return 3
  fi
}

cmd_remove() {
  launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
  if [ -f "$PLIST" ]; then
    rm -f "$PLIST" && echo "removed: $LABEL (plist deleted, job unloaded)"
  else
    echo "nothing to remove: $PLIST does not exist"
  fi
}

cmd_status() {
  local loaded="no" last="never"
  launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 && loaded="yes"
  [ -f "$LAST" ] && last=$(jq -r '.at // "unknown"' "$LAST" 2>/dev/null || echo unknown)
  printf '%-16s %s\n' "label" "$LABEL"
  printf '%-16s %s\n' "plist" "$([ -f "$PLIST" ] && echo "$PLIST" || echo "(not installed)")"
  printf '%-16s %s\n' "loaded" "$loaded"
  printf '%-16s %s\n' "period" "$(period)"
  printf '%-16s %s\n' "earliest hour" "$(cfg '.schedule.hour' 8)"
  printf '%-16s %s\n' "last run" "$last"
  printf '%-16s %s\n' "now" "$(cmd_due 2>&1)"
  printf '%-16s %s\n' "log" "$ROOT/logs/scheduled.log"
}

case "${1:-status}" in
  status)  cmd_status ;;
  due)     shift; cmd_due ;;
  install) shift; cmd_install "$@" ;;
  remove)  shift; cmd_remove ;;
  help|--help|-h) sed -n '18,26p' "$0" | sed 's/^# \{0,1\}//' ;;
  *) echo "usage: schedule.sh [status|due|install|remove]" >&2; exit 64 ;;
esac
