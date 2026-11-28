#!/bin/bash
# notify.sh — send one macOS notification. Used by the daily agent (stage 2).
#
# Usage: bin/notify.sh ["Title"] "Message"
#        With no title, notify.title from config.json is used (default "Mac health agent").
# Exit: 0 sent (or suppressed by quiet hours), 1 osascript failed, 64 bad usage.
#
# Quiet hours: notify.quietHours in config.json suppresses delivery inside the window
# (default 23:00-07:00), except messages starting with a prefix in quietHoursExcept
# (default P0) — a P0 is never silenced.
#
# Note: when fired from a launchd job, the notification is attributed to the calling
# binary (osascript). If that proves unreliable, install `terminal-notifier`
# (brew install terminal-notifier) and swap the last line.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/bin/lib-config.sh"

title="${1:-$(cfg '.notify.title' 'Mac health agent')}"
msg="${2:-}"

if [ -z "$msg" ]; then
  echo "usage: notify.sh <title> <message>" >&2
  exit 64
fi

# Quiet hours (config.json notify.quietHours). 10# forces base 10 so 08:xx is not octal.
in_quiet_hours() {
  local s e now s_m e_m
  s=$(cfg '.notify.quietHours.start' '23:00')
  e=$(cfg '.notify.quietHours.end' '07:00')
  s_m=$(( 10#${s%%:*} * 60 + 10#${s##*:} ))
  e_m=$(( 10#${e%%:*} * 60 + 10#${e##*:} ))
  now=$(( 10#$(date +%H) * 60 + 10#$(date +%M) ))
  if [ "$s_m" -le "$e_m" ]; then
    [ "$now" -ge "$s_m" ] && [ "$now" -lt "$e_m" ]
  else
    [ "$now" -ge "$s_m" ] || [ "$now" -lt "$e_m" ]
  fi
}

if in_quiet_hours; then
  except=$(cfg '.notify.quietHoursExcept | join(",")' 'P0')
  allowed=0
  old_ifs="$IFS"; IFS=','
  for prefix in $except; do
    case "$msg" in "$prefix"*) allowed=1 ;; esac
  done
  IFS="$old_ifs"
  if [ "$allowed" -eq 0 ]; then
    echo "notify: quiet hours $(cfg '.notify.quietHours.start' '23:00')-$(cfg '.notify.quietHours.end' '07:00'), message is not exempt — not sent" >&2
    exit 0
  fi
fi

# Inline into AppleScript: strip the characters that can break the quoted string.
clean_title=$(printf '%s' "$title" | tr -d '"\\' | cut -c1-80)
clean_msg=$(printf '%s' "$msg" | tr -d '"\\' | cut -c1-600)

osascript -e "display notification \"$clean_msg\" with title \"$clean_title\" sound name \"Ping\"" >/dev/null 2>&1 || exit 1
exit 0
