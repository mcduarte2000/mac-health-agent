#!/bin/bash
# allowlist.sh — the three allowlists CFG-04 diffs against a blessed baseline.
#
# Why this exists: "additions to the allowlists (listeners, agents, doctors)"
# is a comparison, so it needs something to compare against. This script is the
# single place that builds the three sets, so the check and the blessing tool
# can never disagree about what "the allowlist" is.
#
# The baseline lives in state/allowlists.json (gitignored: it is machine data).
# It changes only when the owner blesses it, which is the review loop the spec
# describes — a new listener warns until you look at it.
#
# Usage:
#   bin/allowlist.sh sets [--doctors-file <path>]   # JSON of the current sets
#   bin/allowlist.sh diff [--json] [--doctors-file <path>] [--base <path>]
#   bin/allowlist.sh bless [--doctors-file <path>] [--base <path>]
#   bin/allowlist.sh show [--doctors-file <path>] [--base <path>]
#
# --base lets the caller say where the baseline lives; daily-check.sh passes its
# own state dir, and the tests point it at a throwaway one.
#
# Exit: 0 same as baseline, 1 differs, 3 could not build the sets.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BASE="$ROOT/state/allowlists.json"
DOCTORS_FILE=""

# ------------------------------------------------------------------ sets
# listeners: TCP sockets accepting connections, as comm:port. The port is what
# moves when an app picks another one; the process name is what matters for
# "something new started listening".
build_listeners() {
  lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null |
    awk 'NR>1 { p=$9; sub(/.*:/, "", p); if (p != "") print $1 ":" p }' |
    sort -u || true      # lsof exits 1 when nothing is listening: an empty
                         # set is an answer, not a failure
}

# agents: launchd surfaces. Basenames without .plist, so a re-install under a
# versioned path is the same entry — that is what makes the baseline stable.
build_agents() {
  for d in "$HOME/Library/LaunchAgents" /Library/LaunchAgents \
           /Library/LaunchDaemons; do
    [ -d "$d" ] || continue
    ls -1 "$d" 2>/dev/null | grep -e '\.plist$' | sed 's/\.plist$//'
  done | sort -u || true
}

# doctors: brew doctor's own warnings and errors, normalized to one line each.
# The caller may pass a file it already captured, so a run never shells out to
# `brew doctor` twice.
build_doctors() {
  if [ -n "$DOCTORS_FILE" ] && [ -f "$DOCTORS_FILE" ]; then
    grep -E '^(Warning|Error):' "$DOCTORS_FILE" 2>/dev/null
  elif command -v brew >/dev/null 2>&1; then
    brew doctor 2>&1 | grep -E '^(Warning|Error):'
  fi | sed 's/[[:space:]]*$//' | sort -u || true
  # brew doctor exits 1 precisely when it has warnings to report: that is the
  # successful case here, and pipefail would otherwise turn it into "no answer".
}

lines_to_json() {                 # stdin lines -> JSON array
  jq -R -s 'split("\n") | map(select(length > 0))'
}

build_sets() {
  # Test seam (like the stubbed tmutil in T-37): a run that must not touch the
  # real machine supplies its own sets. Not a user-facing feature.
  if [ -n "${MYMAC_ALLOWLIST_SETS:-}" ] && [ -f "${MYMAC_ALLOWLIST_SETS}" ]
  then
    cat "$MYMAC_ALLOWLIST_SETS"
    return 0
  fi
  local l a d
  l=$(build_listeners | lines_to_json) || return 3
  a=$(build_agents | lines_to_json) || return 3
  d=$(build_doctors | lines_to_json) || return 3
  jq -n --argjson l "$l" --argjson a "$a" --argjson d "$d" \
    '{listeners: $l, agents: $a, doctors: $d}'
}

# ------------------------------------------------------------------ diff
# Prints one JSON object: whether a baseline exists, what appeared, what went
# away, and a one-line summary fit for a report detail cell.
build_diff() {
  local cur
  cur=$(build_sets) || return 3
  if [ ! -f "$BASE" ]; then
    jq -n --argjson cur "$cur" \
      '{baseline: false, add_count: 0, rem_count: 0,
        additions: {listeners: [], agents: [], doctors: []},
        removals:  {listeners: [], agents: [], doctors: []},
        current: $cur, summary: "no baseline yet"}' || return 3
    return 0
  fi
  jq -n --slurpfile base "$BASE" --argjson cur "$cur" '
    ($base[0] // {}) as $b
    | ($cur) as $c
    | def ids($k): ($c[$k] // []);
      def old($k): ($b[$k] // []);
      {
        baseline: true,
        additions: {
          listeners: (ids("listeners") - old("listeners")),
          agents:    (ids("agents")    - old("agents")),
          doctors:   (ids("doctors")   - old("doctors"))
        },
        removals: {
          listeners: (old("listeners") - ids("listeners")),
          agents:    (old("agents")    - ids("agents")),
          doctors:   (old("doctors")   - ids("doctors"))
        }
      }
    | .add_count = ((.additions.listeners|length) +
                    (.additions.agents|length) +
                    (.additions.doctors|length))
    | .rem_count = ((.removals.listeners|length) +
                    (.removals.agents|length) +
                    (.removals.doctors|length))
    | .summary =
        "\($c.listeners|length) listeners · \($c.agents|length) agents · " +
        "\($c.doctors|length) doctor warnings" +
        (if (.add_count + .rem_count) == 0 then " unchanged"
         else ", \(.add_count) new / \(.rem_count) gone" end)
  ' || return 3
}

human_diff() {
  local d
  d=$(build_diff) || return 3
  printf '%s\n' "$d" | jq -r '.summary'
  printf '%s\n' "$d" | jq -r '
    .additions | to_entries[] | .key as $k | .value[]
    | "  + \($k): \(.)"'
  printf '%s\n' "$d" | jq -r '
    .removals | to_entries[] | .key as $k | .value[]
    | "  - \($k): \(.)"'
}

# ------------------------------------------------------------------ main
cmd="${1:-sets}"
[ $# -gt 0 ] && shift
as_json=0
BASE_ARG=""
while [ $# -gt 0 ]; do
  case "$1" in
    --json) as_json=1; shift ;;
    --doctors-file) DOCTORS_FILE="${2:-}"; shift 2 ;;
    --base) BASE_ARG="${2:-}"; shift 2 ;;
    *) echo "allowlist: unknown option $1" >&2; exit 64 ;;
  esac
done

[ -n "$BASE_ARG" ] && BASE="$BASE_ARG"

case "$cmd" in
  sets)
    build_sets || exit 3
    ;;
  diff)
    d=$(build_diff) || exit 3
    if [ "$as_json" = 1 ]; then
      printf '%s\n' "$d"
      [ "$(printf '%s' "$d" | jq -r '.add_count + .rem_count')" = 0 ] ||
        exit 1
    else
      human_diff || exit 3
      [ "$(printf '%s' "$d" | jq -r '.add_count + .rem_count')" = 0 ] ||
        exit 1
    fi
    ;;
  bless)
    mkdir -p "$ROOT/state" || exit 3
    before=""
    [ -f "$BASE" ] && before=$(human_diff 2>/dev/null)
    tmp="$BASE.tmp.$$"
    build_sets >"$tmp" || { rm -f "$tmp"; exit 3; }
    mv "$tmp" "$BASE" || exit 3
    printf 'allowlist: baseline written to %s\n' "${BASE#"$ROOT"/}"
    if [ -n "$before" ]; then
      printf 'reviewed and accepted:\n%s\n' "$before"
    else
      printf 'first baseline: every current entry is now the reference\n'
    fi
    ;;
  show)
    build_sets || exit 3
    human_diff || true
    ;;
  help|--help|-h)
    sed -n '8,20p' "$0" | sed 's/^# \{0,1\}//'
    ;;
  *)
    echo "usage: allowlist.sh [sets|diff|bless|show] [--json] [--doctors-file <path>]" >&2
    exit 64
    ;;
esac
