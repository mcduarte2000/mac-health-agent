#!/bin/bash
# scheduled-run.sh — what the launchd job actually calls, once an hour.
#
# launchd cannot express "daily when the Mac happens to be on", so the job is an
# hourly tick and this wrapper decides whether the period is already covered
# (bin/schedule.sh due). Not due → exit 0 and one line in the log; due → the real
# run, with everything in logs/scheduled.log.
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

echo "$(stamp) run: $reason" >>"$LOG"
"$ROOT/bin/daily-run.sh" >>"$LOG" 2>&1
run_rc=$?
echo "$(stamp) run exit=$run_rc" >>"$LOG"
exit "$run_rc"
