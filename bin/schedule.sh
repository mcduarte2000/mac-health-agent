#!/bin/bash
# schedule.sh — the launchd job, with two independent cadences.
#
# Stage 1 (bin/daily-check.sh) is free: ~30 s of shell, no network, no tokens.
# Stage 2 (the Vibe analysis) costs tokens: a real run measured 213k tokens. They
# are therefore scheduled separately — checks can be daily while the analysis is
# weekly, which is the whole point of splitting them.
#
# Design (docs/daily-agent.md §12): launchd fires the wrapper **every hour**, and
# the wrapper asks `due` whether anything is owed. An hourly tick is the only
# shape that survives a machine that is off or asleep at the "right" time: a
# calendar job at 08:00 never runs on a day you are powered down at 08:00.
#
#   schedule.checks   off|daily|weekly|monthly   stage 1 only  (free)
#   schedule.agent    off|daily|weekly|monthly   stage 1 + 2   (tokens)
#   schedule.hour     earliest hour either may start (quiet-hour floor)
#
# Usage:
#   bin/schedule.sh status
#   bin/schedule.sh due          # exit 0 = run now (prints which mode), 1 = not due
#   bin/schedule.sh install [--checks daily|weekly|monthly|off]
#                           [--agent off|daily|weekly|monthly] [--hour N]
#                           [--model <id>] [--dry-run]
#   bin/schedule.sh remove
#
# Exit: 0 ok / due, 1 not due, 3 could not read or write.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/bin/lib-config.sh"
LABEL="local.mymac.health"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LAST="${MYMAC_LAST_RUN:-$ROOT/state/last-run.json}"

checks_period() { cfg '.schedule.checks' daily; }
agent_period()  { cfg '.schedule.agent' off; }

field() {                     # field <jq path> — one value from the last run
  [ -f "$LAST" ] || { printf ''; return 0; }
  jq -r "${1} // \"\"" "$LAST" 2>/dev/null || printf ''
}

# covered <kind> <period> — "0" when this period is already satisfied.
covered() {
  local kind="$1" period="$2" key now
  case "$period" in
    off) echo 1; return 0 ;;                        # never due
    daily|weekly|monthly) : ;;
    *) echo 1; return 0 ;;                          # unknown = never due, loudly
  esac
  case "$period" in
    daily)   key=$(field ".$kind.date");  now=$(date +%Y-%m-%d) ;;
    weekly)  key=$(field ".$kind.week");  now=$(date +%G-W%V) ;;
    monthly) key=$(field ".$kind.month"); now=$(date +%Y-%m) ;;
  esac
  if [ -n "$key" ] && [ "$key" = "$now" ]; then echo 0; else echo 1; fi
}

# ------------------------------------------------------------------ due
# Prints one line and exits 0 when a run is owed: "due: full" (stage 1 + 2) or
# "due: checks" (stage 1 only). The wrapper dispatches on that word.
cmd_due() {
  local cp ap hour now_hour status
  cp=$(checks_period)
  ap=$(agent_period)
  hour=$(cfg '.schedule.hour' 8)
  # MYMAC_NOW_HOUR is the test seam for the quiet-hour gate (T-39): without it the
  # test could only assert "not due" at night and "due" by day.
  now_hour=${MYMAC_NOW_HOUR:-$(date +%H)}
  now_hour=$((10#${now_hour}))
  if [ "${MYMAC_SCHEDULE_FORCE:-0}" != "1" ] &&
     [ "$now_hour" -lt "$((10#${hour}))" ]; then
    echo "not due: quiet until $(printf '%02d' "$((10#${hour}))"):00"
    return 1
  fi
  status=$(field '.status')
  # A full run that broke still covered the checks, so only the agent is retried;
  # but if stage 1 itself failed there is nothing covered at all.
  if [ "$(covered agent "$ap")" = 1 ] && [ "$ap" != "off" ]; then
    if [ "$status" = "failed" ]; then
      echo "due: full (agent $ap, last run did not complete)"
    else
      echo "due: full (agent $ap)"
    fi
    return 0
  fi
  if [ "$(covered checks "$cp")" = 1 ] && [ "$cp" != "off" ]; then
    echo "due: checks (checks $cp)"
    return 0
  fi
  echo "not due: checks $cp, agent $ap — both covered"
  return 1
}

# ------------------------------------------------------------------ plist
# StartInterval 3600 = hourly tick; RunAtLoad false so a login does not spend
# stage-2 tokens; the due check inside the wrapper limits real runs.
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
  local cp="" ap="" hour="" dry=0 model=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --checks) cp="${2:-}"; shift 2 ;;
      --agent)  ap="${2:-}"; shift 2 ;;
      --hour)   hour="${2:-}"; shift 2 ;;
      --model)  model="${2:-}"; shift 2 ;;
      --dry-run) dry=1; shift ;;
      *) echo "schedule: unknown option $1" >&2; return 64 ;;
    esac
  done
  [ -n "$cp" ] || cp=$(checks_period)
  [ -n "$ap" ] || ap=$(agent_period)
  [ -n "$hour" ] || hour=$(cfg '.schedule.hour' 8)
  for v in "$cp" "$ap"; do
    case "$v" in daily|weekly|monthly|off) : ;;
      *) echo "schedule: '$v' is not one of daily|weekly|monthly|off" >&2
         return 64 ;;
    esac
  done
  if [ -n "$model" ] && [ -x "$ROOT/bin/models.sh" ]; then
    if "$ROOT/bin/models.sh" ids 2>/dev/null | grep -qx "$model"; then
      :
    elif [ "$( "$ROOT/bin/models.sh" ids 2>/dev/null | grep -c . )" -eq 0 ]; then
      echo "schedule: no model catalogue to check '$model' against — accepting it" >&2
    else
      echo "schedule: '$model' is not in this build's catalogue" >&2
      echo "  see: bin/models.sh list" >&2
      return 64
    fi
  fi
  [ "$cp" = "off" ] && [ "$ap" = "off" ] &&
    { echo "schedule: both cadences off — nothing would ever run" >&2
      return 64; }

  if [ "$dry" = 1 ]; then
    local tmppl
    tmppl=$(mktemp -t plist) || return 3
    write_plist "$tmppl" || { rm -f "$tmppl"; return 3; }
    echo "# would install $PLIST (checks $cp, agent $ap, earliest hour $hour)"
    cat "$tmppl"
    rm -f "$tmppl"
    return 0
  fi
  mkdir -p "$HOME/Library/LaunchAgents" || return 3
  write_plist "$PLIST" || return 3

  if [ -f "$CFG_FILE" ]; then
    jq --arg cp "$cp" --arg ap "$ap" --argjson h "$((10#${hour}))" \
       ${model:+--arg m "$model"} \
      '.schedule = ((.schedule // {}) + {checks: $cp, agent: $ap, hour: $h})' \
      "$CFG_FILE" >"$CFG_FILE.tmp" && mv "$CFG_FILE.tmp" "$CFG_FILE" ||
      { echo "schedule: could not update $CFG_FILE" >&2; return 3; }
    if [ -n "$model" ]; then
      jq --arg m "$model" '.agent = ((.agent // {}) + {model: $m})' \
        "$CFG_FILE" >"$CFG_FILE.tmp" && mv "$CFG_FILE.tmp" "$CFG_FILE" ||
        { echo "schedule: could not set agent.model in $CFG_FILE" >&2; return 3; }
      echo "  stage-2 model: $model"
    fi
  else
    echo "schedule: no $CFG_FILE — copy config.example.json first" >&2
    return 3
  fi

  launchctl bootout "gui/$(id -u)/$LABEL" >/dev/null 2>&1 || true
  if launchctl bootstrap "gui/$(id -u)" "$PLIST" 2>/dev/null; then
    echo "installed: $LABEL"
    echo "  checks: $cp (free, ~30 s) · agent: $ap (tokens) · from ${hour}:00"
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
  local loaded="no" at="never" cost
  launchctl print "gui/$(id -u)/$LABEL" >/dev/null 2>&1 && loaded="yes"
  [ -f "$LAST" ] && at=$(jq -r '.at // "unknown"' "$LAST" 2>/dev/null || echo unknown)
  cost="free"
  [ "$(agent_period)" != "off" ] && cost="tokens"
  printf '%-16s %s\n' "label" "$LABEL"
  printf '%-16s %s\n' "plist" "$([ -f "$PLIST" ] && echo "$PLIST" || echo "(not installed)")"
  printf '%-16s %s\n' "loaded" "$loaded"
  printf '%-16s %s\n' "checks" "$(checks_period) (free, ~30 s)"
  printf '%-16s %s\n' "agent" "$(agent_period) ($cost)"
  printf '%-16s %s\n' "model" "$(cfg '.agent.model' 'mistral-medium-3.5')"
  printf '%-16s %s\n' "earliest hour" "$(cfg '.schedule.hour' 8)"
  printf '%-16s %s\n' "last run" "$at"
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
