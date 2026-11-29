#!/bin/bash
# scheduled-run.sh — what the launchd job calls, once an hour.
#
# launchd cannot express "daily when the Mac happens to be on", so the job is an
# hourly tick and this wrapper asks bin/schedule.sh which mode is owed:
#
#   due: full     stage 1 + stage 2  (agent cadence — costs tokens)
#   due: checks   stage 1 only       (checks cadence — free)
#   not due       nothing, one log line
#
# Kept deliberately dumb: all the policy is in bin/schedule.sh and config.json.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOG="$ROOT/logs/scheduled.log"
mkdir -p "$ROOT/logs" || exit 3

stamp() { date '+%Y-%m-%d %H:%M:%S'; }

reason=$("$ROOT/bin/schedule.sh" due 2>&1)
rc=$?
if [ "$rc" -ne 0 ]; then
  echo "$(stamp) skip: $reason" >>"$LOG"
  exit 0                    # an idle tick is not a failure
fi

case "$reason" in
  "due: full"*)
    echo "$(stamp) run full: $reason" >>"$LOG"
    "$ROOT/bin/daily-run.sh" >>"$LOG" 2>&1
    ;;
  "due: checks"*)
    echo "$(stamp) run checks-only: $reason" >>"$LOG"
    "$ROOT/bin/daily-run.sh" --no-agent >>"$LOG" 2>&1
    ;;
  *)
    echo "$(stamp) skip: unrecognised due answer '$reason'" >>"$LOG"
    exit 3
    ;;
esac
run_rc=$?
echo "$(stamp) run exit=$run_rc" >>"$LOG"
exit "$run_rc"
