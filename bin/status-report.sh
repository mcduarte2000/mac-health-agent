#!/bin/bash
# status-report.sh — one page on this machine: security, backup, performance, score.
#
# Deterministic and read-only: no LLM, no sudo. It refreshes stage 1
# (bin/daily-check.sh --quiet) unless told not to, then renders the newest JSON in
# four blocks, a health score, the delta since the previous run, the progress of the
# owner's checklist, and an action list.
#
# Labels, severities and each check's verification command are parsed from
# docs/daily-agent.md §5 — one source of truth, no second copy to drift. The checklist
# progress comes from local/hardening-and-maintenance.md (private, gitignored).
#
# Usage: bin/status-report.sh [--no-refresh] [--quiet] [--accept ID "reason"]
#   --no-refresh   reuse the newest reports/checks-*.json, even if stale (fast)
#   --quiet        write the report and print only its path (for run.command)
#   --accept ID    record a risk as accepted in state/accepted-risks.txt and exit
#
# Health score: 100 × (pass + 0.6·warn + 0.4·unverified) / scored, where scored excludes
# `info` rows and accepted risks. It is a glance, not a gate — the exit code is what a
# gate should use. The accepted count is always printed next to it so nothing hides.
#
# Writes reports/status-<stamp>.md and reports/status-<stamp>.html (via bin/report-html.sh,
# single-file, no JavaScript), plus the stable aliases reports/latest.md and
# reports/latest.html — "the latest status" always has the same path. Which formats are
# written is configurable: config.json report.formats (default ["md","html"]).
# The .md is the audit trail and what run.command hands to the Vibe session.
# Exit: 0 green, 1 warnings, 2 failures, 3 could not run (accepted risks
# excluded), same contract as stage 1 (docs/daily-agent.md §0).

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 3
source "$ROOT/bin/lib-config.sh"

W_PASS=$(cfg '.report.scoreWeights.pass' 1)
W_WARN=$(cfg '.report.scoreWeights.warn' 0.6)
W_UNV=$(cfg '.report.scoreWeights.unverified' 0.4)
MAX_ACTIONS=$(cfg '.report.maxActionRows' 20)

SPEC="docs/daily-agent.md"
CHECKLIST="local/hardening-and-maintenance.md"
ACCEPTED="state/accepted-risks.txt"

refresh=1
quiet=0
accept_id=""
accept_reason=""

while [ $# -gt 0 ]; do
  case "$1" in
    --no-refresh) refresh=0 ;;
    --quiet)      quiet=1 ;;
    --accept)
      accept_id="${2:-}"
      accept_reason="${3:-}"
      [ -n "$accept_id" ] || { echo "usage: status-report.sh --accept <CHECK-ID> \"reason\"" >&2; exit 64; }
      shift 2 || true
      [ -n "$accept_reason" ] && shift || true
      ;;
    *) echo "usage: status-report.sh [--no-refresh] [--quiet] [--accept ID \"reason\"]" >&2; exit 64 ;;
  esac
  [ $# -gt 0 ] && shift
done

mkdir -p reports state || exit 3

# ---------------------------------------------------------------- data
if [ "$refresh" -eq 1 ]; then
  bin/daily-check.sh --quiet || true      # exit 1/2 is a finding, not an error
fi

json=$(ls -t reports/checks-*.json 2>/dev/null | head -1)
if [ -z "$json" ] || [ ! -f "$json" ]; then
  echo "status-report: no stage-1 report yet — run bin/daily-check.sh" >&2
  exit 3
fi
jq -e . "$json" >/dev/null 2>&1 || { echo "status-report: $json is not valid JSON" >&2; exit 3; }
prev=$(ls -t reports/checks-*.json 2>/dev/null | sed -n '2p')

touch "$ACCEPTED" 2>/dev/null || true
acc_json=$(jq -R -s 'split("\n") | map(select(test("^[A-Z]+-[0-9]+"))) | map(split(" ")[0] | sub("#$";""))' "$ACCEPTED" 2>/dev/null || echo '[]')

# --accept: record a decision, then stop. The check keeps running and keeps its status;
# it only leaves the action list, with the reason on record.
if [ -n "$accept_id" ]; then
  if ! jq -e --arg id "$accept_id" 'any(.checks[]; .id == $id)' "$json" >/dev/null 2>&1; then
    echo "status-report: $accept_id is not a check in $(basename "$json")" >&2
    exit 64
  fi
  if jq -e --arg id "$accept_id" 'index($id)' <<<"$acc_json" >/dev/null 2>&1; then
    echo "status-report: $accept_id is already accepted" >&2
    exit 64
  fi
  printf '%s  # %s — accepted %s\n' "$accept_id" "${accept_reason:-no reason given}" "$(date +%Y-%m-%d)" >>"$ACCEPTED"
  echo "accepted $accept_id → $ACCEPTED"
  exit 0
fi

TMP=$(mktemp -t statusreport) || exit 3
LABELS=$(mktemp -t statuslabels) || exit 3
trap 'rm -f "$TMP" "$LABELS"' EXIT

# id <TAB> severity <TAB> label <TAB> verification command, from the checklist spec.
# Cells may hold an escaped pipe (\|); protect it before the split, restore it after.
awk '
  /^\| (SEC|UPD|VUL|HLT|BKP|SRV|CFG)-[0-9]+ \|/ {
    line = $0
    gsub(/[\\][|]/, "@P@", line)
    split(line, f, "|")
    id = f[2]; sev = f[3]; lab = f[4]; cmd = f[5]; rec = f[8]; fix = f[9]
    gsub(/^[ \t]+|[ \t]+$/, "", id)
    gsub(/^[ \t]+|[ \t]+$/, "", lab)
    gsub(/^[ \t]+|[ \t]+$/, "", cmd)
    gsub(/^[ \t]+|[ \t]+$/, "", rec)
    gsub(/^[ \t]+|[ \t]+$/, "", fix)
    gsub(/`/, "", lab); gsub(/`/, "", cmd); gsub(/`/, "", rec)
    gsub(/@P@/, "|", cmd); gsub(/@P@/, "|", rec)
    if (match(sev, /P[0-9]/)) sev = substr(sev, RSTART, 2)
    print id "\t" sev "\t" lab "\t" cmd "\t" rec "\t" fix
  }' "$SPEC" >"$LABELS" 2>/dev/null

# ---------------------------------------------------------------- render
counts() {                                # counts <regex> — non-accepted rows
  jq -r --arg re "$1" --argjson acc "$acc_json" '
    [.checks[] | select(.id | test($re)) | select((.id as $i | $acc | index($i)) == null)] as $r
    | "\($r | length) checks · \($r | map(select(.status=="pass")) | length) pass"
      + " · \($r | map(select(.status=="warn")) | length) warn"
      + " · \($r | map(select(.status=="fail")) | length) fail"' "$json"
}

rows() {                                  # rows <regex> <all|problems> — markdown table with header
  echo "| Status | ID | Check | Value | Expected | Recommendation | Fix by |"
  echo "|---|---|---|---|---|---|---|"
  jq -r --arg re "$1" --arg mode "$2" '
    .checks[] | select(.id | test($re))
    | select($mode == "all" or (.status == "fail" or .status == "warn" or .status == "unverified"))
    | [.id, .status, .value, .expected, .detail] | @tsv' "$json" |
  awk -F'\t' -v labfile="$LABELS" '
    BEGIN { while ((getline line < labfile) > 0) { split(line, a, "\t"); L[a[1]] = a[3]; R[a[1]] = a[5]; F[a[1]] = a[6] } close(labfile) }
    {
      st = ($2 == "pass") ? "ok" : $2
      lab = ($1 in L) ? L[$1] : $1
      rec = ($1 in R) ? R[$1] : "—"
      fix = ($1 in F) ? F[$1] : "owner"
      v = $3; e = $4
      gsub(/\|/, "\\|", lab); gsub(/\|/, "\\|", v); gsub(/\|/, "\\|", e); gsub(/\|/, "\\|", rec)
      printf "| %s | %s | %s | %s | %s | %s | %s |\n", st, $1, lab, v, e, rec, fix
    }'
}

score() {
  # weights come from config.json (report.scoreWeights), env not needed: they are pure tuning
  jq -r --argjson acc "$acc_json" --arg wp "$W_PASS" --arg ww "$W_WARN" --arg wu "$W_UNV" '
    [ .checks[] | select(.status != "info") | select((.id as $i | $acc | index($i)) == null) ] as $r
    | ($r | map(select(.status=="pass")) | length) as $p
    | ($r | map(select(.status=="warn")) | length) as $w
    | ($r | map(select(.status=="unverified")) | length) as $u
    | ($r | length) as $n
    | if $n == 0 then "n/a"
      else (100 * ($p * ($wp|tonumber) + $w * ($ww|tonumber) + $u * ($wu|tonumber)) / $n | round) as $s
        | "\($s)/100 \(if $s >= 90 then "good" elif $s >= 70 then "fair" elif $s >= 50 then "degraded" else "poor" end)"
      end' "$json"
}

accepted_list() {
  echo "| ID | Status | Detail |"
  echo "|---|---|---|"
  jq -r --argjson acc "$acc_json" '
    .checks[] | select(.id as $i | $acc | index($i)) as $c
    | "| \($c.id) | \($c.status) | \($c.detail | gsub("\|"; "\\|")) |"' "$json" 2>/dev/null | sed -n '1,12p'
}

delta() {
  [ -n "$prev" ] && [ -f "$prev" ] || return 0
  jq -s -r --argjson acc "$acc_json" '
    .[0].checks as $p | .[1].checks as $c
    | (reduce $p[] as $x ({}; .[$x.id] = $x.status)) as $pm
    | [ $c[] | . as $row | ($pm[$row.id] // "absent") as $b
        | select(($row.id as $i | $acc | index($i)) == null)
        | select($row.status != "info")
        | if ($b == "pass" or $b == "info" or $b == "absent") and ($row.status == "fail" or $row.status == "warn" or $row.status == "unverified")
            then "worse\t\($row.id)\t\($b)\t\($row.status)"
          elif ($b == "fail" or $b == "warn" or $b == "unverified") and ($row.status == "pass" or $row.status == "info")
            then "resolved\t\($row.id)\t\($b)\t\($row.status)"
          else empty end ] | .[]
  ' "$prev" "$json" 2>/dev/null |
  awk -F'\t' -v labfile="$LABELS" '
    BEGIN { while ((getline line < labfile) > 0) { split(line, a, "\t"); L[a[1]] = a[3] } close(labfile) }
    { printf "  %-9s %-8s %s (%s → %s)\n", $1, $2, L[$2], $3, $4 }'
}

checklist() {
  [ -f "$CHECKLIST" ] || { echo "  no local checklist — copy local.example/ to local/"; return 0; }
  awk '
    /^## (Phase|Fase)/ {
      p = $0; sub(/^## /, "", p); gsub(/\xe2\x80\x94/, "-", p)
      if (!(p in seen)) { seen[p] = 1; order[++n] = p }
      phase = p; next
    }
    /^- \[x\]/ { done[phase]++ ; next }
    /^- \[ \]/ { open[phase]++ ; next }
    END {
      for (i = 1; i <= n; i++) {
        p = order[i]; d = (p in done) ? done[p] : 0; o = (p in open) ? open[p] : 0
        if (d + o == 0) { printf "  %s · -\n", p; continue }
        printf "  %s · %d/%d\n", p, d, d + o
        td += d; to += o
      }
      if (td + to > 0) printf "  %s · %d/%d\n", "TOTAL", td, td + to
    }' "$CHECKLIST"
}

actions() {
  echo "| Sev | ID | Check | State (observed) | Recommendation | Fix by | Verify with |"
  echo "|---|---|---|---|---|---|---|"
  jq -r --argjson acc "$acc_json" '
    .checks[] | select(.status == "fail" or .status == "warn")
    | select((.id as $i | $acc | index($i)) == null)
    | [.id, .detail] | @tsv' "$json" |
  awk -F'\t' -v labfile="$LABELS" '
    BEGIN { while ((getline line < labfile) > 0) { split(line, a, "\t"); S[a[1]] = a[2]; L[a[1]] = a[3]; C[a[1]] = a[4]; R[a[1]] = a[5]; F[a[1]] = a[6] } close(labfile) }
    {
      lab = ($1 in L) ? L[$1] : $1; rec = ($1 in R) ? R[$1] : "—"; fix = ($1 in F) ? F[$1] : "owner"
      ver = ($1 in C) ? C[$1] : ""
      d = $2
      gsub(/\|/, "\\|", lab); gsub(/\|/, "\\|", rec); gsub(/\|/, "\\|", d); gsub(/\|/, "\\|", ver)
      printf "| %s | %s | %s | %s | %s | %s | %s |\n", S[$1], $1, lab, substr(d, 1, 100), rec, fix, substr(ver, 1, 60)
    }' | sed -n "1,${MAX_ACTIONS}p"
}

# ---------------------------------------------------------------- assemble
{
  echo "# $(scutil --get LocalHostName 2>/dev/null || hostname) — machine status"
  echo
  echo "$(date '+%Y-%m-%d %H:%M') · $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion)) · up $(uptime | sed 's/.*up *//; s/,.*//')"
  echo "health $(score) · $(jq -r '(.checks | length)' "$json") checks · source $(basename "$json")"
  echo
  echo "SECURITY & HARDENING — SEC / UPD / VUL"
  echo "  $(counts '^(SEC|UPD|VUL)-')"
  rows '^(SEC|UPD|VUL)-' all

  echo
  echo "BACKUP — BKP"
  echo "  $(counts '^BKP-')"
  rows '^BKP-' all

  echo
  echo "PERFORMANCE & CAPACITY — HLT"
  echo "  $(counts '^HLT-')"
  rows '^HLT-' all

  echo
  echo "SERVICES & CONFIGURATION — SRV / CFG"
  echo "  $(counts '^(SRV|CFG)-')"
  rows '^(SRV|CFG)-' problems

  if [ -n "$prev" ] && [ -f "$prev" ]; then
    echo
    echo "CHANGED SINCE $(basename "$prev" .json | sed 's/^checks-//')"
    out=$(delta)
    if [ -z "$out" ]; then echo "  nothing changed"; else echo "$out"; fi
  fi

  echo
  echo "HARDENING CHECKLIST — $CHECKLIST"
  checklist

  acc_count=$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.id as $i | $acc | index($i))] | length' "$json" 2>/dev/null || echo 0)
  if [ "${acc_count:-0}" -gt 0 ]; then
    echo
    echo "ACCEPTED RISKS — $ACCEPTED ($acc_count)"
    accepted_list
  fi

  echo
  echo "ACTIONS"
  if [ "$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.status=="fail" or .status=="warn") | select((.id as $i | $acc | index($i)) == null)] | length' "$json")" -eq 0 ]; then
    echo "  nothing to do."
  else
    actions
  fi
} >"$TMP"

# ---- write the configured formats + the stable latest.* aliases ----
FORMATS=$(cfg '.report.formats | join(",")' 'md,html')
stamp="status-$(date +%Y-%m-%d-%H%M)"
mdfile="reports/$stamp.md"
htmlfile=""
cp "$TMP" "$mdfile" || exit 3          # md is the primary format, always written
case ",$FORMATS," in
  *,html,*) bin/report-html.sh "$mdfile" "reports/$stamp.html" >/dev/null 2>&1 \
              && htmlfile="reports/$stamp.html" || htmlfile="" ;;
esac
cp "$mdfile" reports/latest.md || exit 3
[ -n "$htmlfile" ] && cp "$htmlfile" reports/latest.html

if [ "$quiet" -eq 1 ]; then
  echo "$mdfile${htmlfile:+ $htmlfile}"
else
  cat "$TMP"
  echo
  echo "  saved to: $mdfile${htmlfile:+ and $htmlfile} (also reports/latest.md${htmlfile:+, reports/latest.html})"
fi

fails=$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.status=="fail") | select((.id as $i | $acc | index($i)) == null)] | length' "$json")
warns=$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.status=="warn") | select((.id as $i | $acc | index($i)) == null)] | length' "$json")
[ "$fails" -gt 0 ] && exit 2
[ "$warns" -gt 0 ] && exit 1
exit 0
