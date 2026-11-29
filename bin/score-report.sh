#!/bin/bash
# score-report.sh — grade a stage-2 report against the facts it was given.
#
# "Which model writes a better report" is otherwise an opinion. This scores the
# artefact on things that are checkable without another model:
#
#   structure   20  the five `##` sections of the §10 template are present
#   provenance  20  names the checks file it used, the health score, the status page
#   coverage    20  names the `warn` and `fail` IDs that the JSON actually contains
#   facts       10  also carries the *value* of those rows, not just their IDs
#   precision   15  cites no ID the JSON and the spec do not define (invention)
#   counts       5  repeats the JSON's own totals
#   action      10  a P0/P1 row carries a runnable command
#
# Usage:
#   bin/score-report.sh <report.md> [<checks.json>] [--json]
#
# The JSON defaults to the newest reports/checks-*.json. Exit 0 always when the
# report exists; 3 when it does not (a missing report cannot be scored).

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPORT="${1:-}"
[ -n "$REPORT" ] && shift || true
JSON="${1:-}"
case "${JSON:-}" in --json) JSON=""; set -- --json ;; esac
AS_JSON=0
for a in "$@"; do [ "$a" = "--json" ] && AS_JSON=1; done

[ -n "$REPORT" ] || { echo "usage: score-report.sh <report.md> [<checks.json>] [--json]" >&2; exit 64; }
[ -f "$REPORT" ] || { echo "score-report: no such report: $REPORT" >&2; exit 3; }
# Prefer the JSON the report says it used: comparing against a newer file would
# punish a report for being older than the next run.
if [ -z "$JSON" ]; then
  cited_json=$(grep -oE 'checks-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}\.json' "$REPORT" |
               head -1)
  if [ -n "$cited_json" ] && [ -f "$ROOT/reports/$cited_json" ]; then
    JSON="$ROOT/reports/$cited_json"
  else
    JSON=$(ls -t "$ROOT"/reports/checks-*.json 2>/dev/null | head -1)
  fi
fi
[ -f "${JSON:-/nonexistent}" ] || { echo "score-report: no checks JSON to compare against" >&2; exit 3; }

# ---------------------------------------------------------------- structure
structure=0
for h in "needs action" "watch" "changed" "unverified" "environment"; do
  grep -qi "^#\+ .*$h" "$REPORT" && structure=$((structure + 4))
done
grep -qi "verdict" "$REPORT" && structure=$((structure + 0))   # verdict is a line, not a heading

# ---------------------------------------------------------------- provenance
provenance=0
# Names the checks file it used. Not "the file still exists": GFS rotation can
# delete it, and a report is not worse for having outlived its input.
grep -qE 'checks-[0-9]{4}-[0-9]{2}-[0-9]{2}-[0-9]{4}\.json' "$REPORT" &&
  provenance=$((provenance + 10))
grep -qiE "health score|/100" "$REPORT" && provenance=$((provenance + 5))
grep -qiE "status-[0-9]{4}-[0-9]{2}-[0-9]{2}|reports/status-" "$REPORT" &&
  provenance=$((provenance + 5))

# ---------------------------------------------------------------- coverage
# The universe of legitimate IDs is what the JSON emitted PLUS every ID the spec
# defines: a check that is silent this run is not an invention.
all_ids=$({
  jq -r '.checks[].id' "$JSON" 2>/dev/null
  grep -oE '^\| (SEC|UPD|VUL|HLT|BKP|SRV|CFG)-[0-9]+ ' "$ROOT/docs/daily-agent.md" 2>/dev/null |
    sed 's/^| //; s/ $//'
} | sort -u)
hot_ids=$(jq -r '.checks[] | select(.status=="warn" or .status=="fail") | .id' "$JSON" 2>/dev/null | sort -u)
cited=$(grep -oE '\b(SEC|UPD|VUL|HLT|BKP|SRV|CFG)-[0-9]+\b' "$REPORT" | sort -u)
hot_n=$(printf '%s\n' "$hot_ids" | grep -c . || true)
hot_hit=0
if [ "$hot_n" -gt 0 ]; then
  hot_hit=$(comm -12 <(printf '%s\n' "$hot_ids") <(printf '%s\n' "$cited") | grep -c . || true)
  coverage=$(( hot_hit * 20 / hot_n ))
else
  coverage=20
fi

# ---------------------------------------------------------------- facts
# Naming a check is cheap; carrying its measured value is the actual work. Each
# warn/fail row contributes one token from its `value` that must appear.
facts=0
facts_hit=0
if [ "$hot_n" -gt 0 ]; then
  while IFS='|' read -r fid fval; do
    [ -n "$fid" ] || continue
    tok=$(printf '%s' "$fval" | grep -oE '[0-9]+([.][0-9]+)?|[A-Za-z_/.-]{4,}' |
          head -1)
    [ -n "$tok" ] || continue
    grep -qF -- "$tok" "$REPORT" && facts_hit=$((facts_hit + 1))
  done <<EOF
$(jq -r '.checks[] | select(.status=="warn" or .status=="fail") | "\(.id)|\(.value)"' "$JSON" 2>/dev/null)
EOF
  facts=$(( facts_hit * 10 / hot_n ))
else
  facts=10
fi

# ---------------------------------------------------------------- precision
invented=$(comm -23 <(printf '%s\n' "$cited") <(printf '%s\n' "$all_ids") | grep -c . || true)
precision=15
[ "$invented" -gt 0 ] && precision=$(( 15 - invented * 5 ))
[ "$precision" -lt 0 ] && precision=0

# ---------------------------------------------------------------- counts
# The report must not paraphrase the totals: each non-zero count in the JSON has
# to appear as a number in the text.
counts=0
matched=0
total_counts=0
for st in pass warn fail unverified info; do
  n=$(jq -r --arg s "$st" '.counts[$s] // 0' "$JSON" 2>/dev/null)
  [ "${n:-0}" -gt 0 ] || continue
  total_counts=$((total_counts + 1))
  grep -qE "(^|[^0-9])$n([^0-9]|$)" "$REPORT" && matched=$((matched + 1))
done
if [ "$total_counts" -gt 0 ]; then
  counts=$(( matched * 5 / total_counts ))
else
  counts=5
fi

# ---------------------------------------------------------------- actionability
action=0
grep -qE '`[^`]*(sudo |sw_vers|tmutil|softwareupdate|brew |launchctl|defaults |fdesetup|scutil|socketfilterfw)' \
  "$REPORT" && action=10

total=$((structure + provenance + coverage + facts + precision + counts + action))

if [ "$AS_JSON" = 1 ]; then
  jq -n --arg report "$(basename "$REPORT")" --argjson t "$total" \
        --argjson st "$structure" --argjson pv "$provenance" \
        --argjson cv "$coverage" --argjson pr "$precision" --argjson ac "$action" \
        --argjson ct "$counts" --argjson cm "$matched" \
        --argjson ft "$facts" --argjson fh "$facts_hit" \
        --argjson hot "$hot_n" --argjson hit "$hot_hit" --argjson inv "$invented" \
        --argjson bytes "$(wc -c <"$REPORT" | tr -d ' ')" \
    '{report: $report, score: $t, bytes: $bytes,
      structure: $st, provenance: $pv, coverage: $cv, precision: $pr,
      counts: $ct, facts: $ft, facts_cited: $fh, action: $ac,
      hot_ids: $hot, hot_cited: $hit, invented_ids: $inv}'
else
  printf '%-44s %3d/100\n' "$(basename "$REPORT")" "$total"
  printf '   structure  %2d/20   provenance %2d/20   coverage %2d/20 (%d/%d warn+fail IDs)\n' \
    "$structure" "$provenance" "$coverage" "$hot_hit" "$hot_n"
  printf '   facts      %2d/10 (%d values cited)\n' "$facts" "$facts_hit"
  printf '   precision  %2d/15   counts     %2d/5 (%d matched)   action %2d/10\n' \
    "$precision" "$counts" "$matched" "$action"
  printf '   %s bytes\n' "$(wc -c <"$REPORT" | tr -d ' ')"
  [ "$invented" -gt 0 ] && printf '   invented IDs: %s\n' \
    "$(comm -23 <(printf '%s\n' "$cited") <(printf '%s\n' "$all_ids") | tr '\n' ' ')"
fi
