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
# plus reports/report-<stamp>.json — the machine-basis record the next AI run reads — and
# the stable aliases reports/latest.md / .html / .json.
# The html is single-file, no JavaScript. Which formats are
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

# ---------------------------------------------------------------- report JSON
# The machine-basis record the next AI run reads: reports/report-<stamp>.json plus the
# stable alias reports/latest.json. Schema: docs/architecture.md §data contracts.
# Privacy: the raw serial/UUID are read locally, hashed into machine_key, never written.
SCHEMA_VERSION="1.0"
COLLECTOR="dev-$(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
REPORT_ID="RPT-$(date +%Y%m%d-%H%M)-$(git rev-parse --short HEAD 2>/dev/null || echo local)"
GEN_ISO=$(date -u +%Y-%m-%dT%H:%M:%SZ)

build_report_json() {   # $1 = checks json, $2 = out path
  local hw model_name model_id board device_url chip cores_line gpu mem_bytes disk_gb arch
  local serial uuid mkey
  hw=$(system_profiler SPHardwareDataType 2>/dev/null)
  model_name=$(printf '%s\n' "$hw" | awk -F': *' '/Model Name/{print $2; exit}')
  model_id=$(printf '%s\n' "$hw" | awk -F': *' '/Model Identifier/{print $2; exit}')
  chip=$(printf '%s\n' "$hw" | awk -F': *' '/^ *Chip/{print $2; exit}')
  # Platform code (board) and the public device database page for this model. The
  # link is built from the model identifier, so it follows the machine it runs on.
  board=$(board_code)
  device_url=""
  if [ -n "$model_id" ]; then
    device_url="https://appledb.dev/device/$model_id.html?filter=release"
  fi
  cores_line=$(printf '%s\n' "$hw" | awk -F': *' '/Total Number of Cores/{print $2; exit}')
  gpu=$(system_profiler SPDisplaysDataType 2>/dev/null | awk -F': *' '/Total Number of Cores/{gsub(/[^0-9]/,"",$2); print $2; exit}')
  mem_bytes=$(sysctl -n hw.memsize 2>/dev/null)
  disk_gb=$(diskutil info disk0 2>/dev/null | awk '/Disk Size/{gsub(/[^0-9.]/,"",$3); print int($3+0.5); exit}')
  arch=$(uname -m)
  serial=$(printf '%s\n' "$hw" | awk -F': *' '/Serial Number/{print $2; exit}')
  uuid=$(printf '%s\n' "$hw" | awk -F': *' '/Hardware UUID/{print $2; exit}')
  mkey="sha256:$(printf '%s%s' "$serial" "$uuid" | shasum -a 256 2>/dev/null | awk '{print $1}')"
  [ -n "$serial" ] || mkey="unavailable"
  local p_cores e_cores
  p_cores=$(printf '%s' "$cores_line" | sed -n 's/.*(\([0-9]*\) [Pp]erformance.*/\1/p')
  e_cores=$(printf '%s' "$cores_line" | sed -n 's/.*and \([0-9]*\) [Ee]fficiency.*/\1/p')
  local os_ver os_build kernel mdm
  os_ver=$(sw_vers -productVersion); os_build=$(sw_vers -buildVersion); kernel="Darwin $(uname -r)"
  mdm=$(profiles status -type enrollment 2>/dev/null | grep -qi '^MDM enrollment: *Yes' && echo enrolled || \
      (profiles status -type enrollment 2>/dev/null | grep -qi '^MDM enrollment: *No' && echo "not enrolled" || echo unknown))

  jq -n --argjson checks "$(jq -c '.checks' "$1")" \
    --arg report_id "$REPORT_ID" --arg gen "$GEN_ISO" --arg schema "$SCHEMA_VERSION" --arg collector "$COLLECTOR" \
    --arg model_name "$model_name" --arg model_id "$model_id" --arg chip "$chip" \
    --arg board "$board" --arg device_url "$device_url" \
    --argjson p "${p_cores:-0}" --argjson e "${e_cores:-0}" --argjson gpu "${gpu:-0}" \
    --argjson mem_gib "$(( (mem_bytes + 1073741823) / 1073741824 ))" \
    --argjson storage_gb "${disk_gb:-0}" --arg arch "$arch" --arg mkey "$mkey" \
    --arg os_ver "$os_ver" --arg os_build "$os_build" --arg kernel "$kernel" --arg mdm "$mdm" \
    --arg user "$USER" \
    --arg fv "$(jq -r '.checks[] | select(.id=="SEC-01") | .value' "$1")" \
    --arg sip "$(jq -r '.checks[] | select(.id=="SEC-02") | .value' "$1")" \
    --arg gk "$(jq -r '.checks[] | select(.id=="SEC-03") | .value' "$1")" \
    --arg fw "$(jq -r '.checks[] | select(.id=="SEC-04") | .value' "$1")" \
    --arg stealth "$(jq -r '.checks[] | select(.id=="SEC-05") | .value' "$1")" \
    --arg ssv "$(jq -r '.checks[] | select(.id=="SEC-21") | .value' "$1")" \
    --arg xprotect "$(jq -r '.checks[] | select(.id=="UPD-06") | .value' "$1")" \
    --arg pending "$(jq -r '.checks[] | select(.id=="UPD-01") | .value' "$1")" \
    '{
      report_id: $report_id, generated_at: $gen, schema_version: $schema, collector_version: $collector,
      machine: {
        machine_name: $user, machine_key: $mkey, model_name: $model_name, model_identifier: $model_id,
        board: $board, device_url: $device_url,
        soc: $chip, cores: {p: $p, e: $e, gpu: $gpu}, memory_gib: $mem_gib, storage_gb: $storage_gb, arch: $arch
      },
      os: {version: $os_ver, build: $os_build, kernel: $kernel},
      posture: {filevault: $fv, sip: $sip, authenticated_root: $ssv, gatekeeper: $gk,
                firewall: $fw, firewall_stealth: $stealth, mdm_enrolled: $mdm},
      patch: {xprotect_version: $xprotect, pending_updates: ($pending | tonumber? // 0), last_check_at: $gen},
      result: {
        status: (if any($checks[]; .status == "fail") then "FAIL"
                 elif any($checks[]; .status == "warn") then "WARN"
                 elif any($checks[]; .status == "unverified") then "UNKNOWN" else "OK" end),
        pass: ([ $checks[] | select(.status=="pass")] | length),
        warn: ([ $checks[] | select(.status=="warn")] | length),
        fail: ([ $checks[] | select(.status=="fail")] | length),
        unverified: ([ $checks[] | select(.status=="unverified")] | length),
        info: ([ $checks[] | select(.status=="info")] | length)
      },
      pii: {owner: $user, raw_serial: "redacted"},
      checks: $checks
    }' >"$2"
}

stamp_now="$(date +%Y-%m-%d-%H%M)"
REPORT_JSON="reports/report-$stamp_now.json"
build_report_json "$json" "$REPORT_JSON" || { echo "status-report: could not build report JSON" >&2; exit 3; }
cp "$REPORT_JSON" reports/latest.json || exit 3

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
    id = f[2]; sev = f[3]; lab = f[4]; cmd = f[5]; rec = f[8]; why = f[9]; links = f[10]; fix = f[11]
    gsub(/^[ \t]+|[ \t]+$/, "", id)
    gsub(/^[ \t]+|[ \t]+$/, "", lab)
    gsub(/^[ \t]+|[ \t]+$/, "", cmd)
    gsub(/^[ \t]+|[ \t]+$/, "", rec)
    gsub(/^[ \t]+|[ \t]+$/, "", why)
    gsub(/^[ \t]+|[ \t]+$/, "", links)
    gsub(/^[ \t]+|[ \t]+$/, "", fix)
    gsub(/@P@/, "\\|", cmd); gsub(/@P@/, "\\|", rec); gsub(/@P@/, "\\|", why)
    if (match(sev, /P[0-9]/)) sev = substr(sev, RSTART, 2)
    print id "\t" sev "\t" lab "\t" cmd "\t" rec "\t" why "\t" links "\t" fix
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
  tbl=$(jq -r --arg re "$1" --arg mode "$2" '
    .checks[] | select(.id | test($re))
    | select($mode == "all" or (.status == "fail" or .status == "warn" or .status == "unverified"))
    | [.id, .status, .value, .expected, .detail] | @tsv' "$json" |
  awk -F'\t' -v labfile="$LABELS" '
    BEGIN { while ((getline line < labfile) > 0) { split(line, a, "\t"); L[a[1]] = a[3]; R[a[1]] = a[5]; W[a[1]] = a[6]; K[a[1]] = a[7]; F[a[1]] = a[8] } close(labfile) }
    {
      st = ($2 == "pass") ? "✓ ok" : ($2 == "warn") ? "⚠ warn" : ($2 == "fail") ? "✖ fail" : ($2 == "info") ? "ℹ info" : "? unverified"
      lab = ($1 in L) ? L[$1] : $1
      rec = ($1 in R) ? R[$1] : "—"
      why = ($1 in W) ? W[$1] : "—"
      lnk = ($1 in K) ? K[$1] : "—"
      fix = ($2 == "pass") ? "—" : (($1 in F) ? F[$1] : "owner")   # nothing to fix when OK
      v = $3; e = $4
      # For count-valued checks (e.g. "21" orphans, "3" world-writable apps) the
      # detail carries the actual list — without it the number is not actionable.
      if (v ~ /^[0-9]+$/ && $5 != "" && $5 != "—") v = v " — " $5
      gsub(/[|]/, "\\|", v); gsub(/[|]/, "\\|", e)
      printf "| %s | %s | %s | %s | %s | %s | %s | %s | %s |\n", st, $1, lab, v, e, rec, why, lnk, fix
    }')
  if [ -z "$tbl" ]; then
    echo "  ✓ all matching checks pass — nothing to report here"
  else
    echo "| Status | ID | Check | Value | Expected | Recommendation | Why | Links | Fix by |"
    echo "|---|---|---|---|---|---|---|---|---|"
    printf '%s\n' "$tbl"
  fi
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
    | "| \($c.id) | \($c.status) | \($c.detail | gsub("\\|"; "\\\\|")) |"' "$json" 2>/dev/null | sed -n '1,12p'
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
  [ -f "$CHECKLIST" ] || { echo "| — | no local checklist — copy local.example/ to local/ |"; return 0; }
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
        if (d + o == 0) { printf "| %s | — (no items) |\n", p; continue }
        printf "| %s | %d/%d |\n", p, d, d + o
        td += d; to += o
      }
      if (td + to > 0) printf "| **TOTAL** | **%d/%d** |\n", td, td + to
    }' "$CHECKLIST"
}

actions() {
  echo "| Sev | ID | Check | State (observed) | Recommendation | Why | Links | Fix by | Verify with |"
  echo "|---|---|---|---|---|---|---|---|---|"
  jq -r --argjson acc "$acc_json" '
    [ .checks[] | select(.status == "fail" or .status == "warn")
      | select((.id as $i | $acc | index($i)) == null)
      | {id, status, value} ]
    | sort_by(if .status == "fail" then 0 else 1 end)
    | .[] | [.id, .status, .value] | @tsv' "$json" |
  awk -F'\t' -v labfile="$LABELS" '
    BEGIN { while ((getline line < labfile) > 0) { split(line, a, "\t"); S[a[1]] = a[2]; L[a[1]] = a[3]; C[a[1]] = a[4]; R[a[1]] = a[5]; W[a[1]] = a[6]; K[a[1]] = a[7]; F[a[1]] = a[8] } close(labfile) }
    {
      lab = ($1 in L) ? L[$1] : $1; rec = ($1 in R) ? R[$1] : "—"; why = ($1 in W) ? W[$1] : "—"; lnk = ($1 in K) ? K[$1] : "—"; fix = ($1 in F) ? F[$1] : "owner"
      ver = ($1 in C) ? C[$1] : ""
      d = $3
      mark = ($2 == "fail") ? "✖" : "⚠"
      gsub(/[|]/, "\\|", d)
      printf "| %s %s | %s | %s | %s | %s | %s | %s | %s | %s |\n", mark, S[$1], $1, lab, substr(d, 1, 100), rec, why, lnk, fix, substr(ver, 1, 60)
    }' | sed -n "1,${MAX_ACTIONS}p"
}

# ---------------------------------------------------------------- assemble
{
  echo "# $(scutil --get LocalHostName 2>/dev/null || hostname) — machine status"
  echo
  echo "$(date '+%Y-%m-%d %H:%M') · $(sw_vers -productName) $(sw_vers -productVersion) ($(sw_vers -buildVersion)) · up $(uptime | sed 's/.*up *//; s/,.*//') · health $(score) · $(jq -r '[.checks[].status] | "\(map(select(.=="pass"))|length) pass · \(map(select(.=="warn"))|length) warn · \(map(select(.=="fail"))|length) fail · \(map(select(.=="unverified"))|length) unverified · \(map(select(.=="info"))|length) info"' "$json") · $(jq -r '(.checks | length)' "$json") checks · source $(basename "$json")"
  echo
  echo "MACHINE BASIS — $(jq -r '.report_id' "$REPORT_JSON")"
  echo "| Group | Field | Value |"
  echo "|---|---|---|"
  jq -r --arg ikon_ok "✓" --arg ikon_bad "✖" --arg ikon_unk "?" '
    def post($v): (if $v == "on" or $v == "enabled" then $ikon_ok + " " + $v
                   elif $v == "not enrolled" then "ℹ " + $v   # normal for a personal Mac, not a failure
                   elif $v == "unknown" or $v == "" then $ikon_unk + " " + ($v // "unknown")
                   else $ikon_bad + " " + $v end);
    (["report","report_id",.report_id], ["report","generated_at",.generated_at],
     ["report","schema_version",.schema_version], ["report","collector_version",.collector_version],
     ["machine","machine_name",.machine.machine_name], ["machine","machine_key",.machine.machine_key],
     ["machine","model",.machine.model_name + " (" + .machine.model_identifier + ")"],
     ["machine","board",(if (.machine.board // "") == "" then "unknown (ioreg unreadable)" else .machine.board end)],
     ["machine","device",(if (.machine.device_url // "") == "" then "unknown"
                           else "[AppleDB — " + .machine.model_identifier + " ↗](" + .machine.device_url + ") — specs and the software it is offered" end)],
     ["machine","soc",.machine.soc],
     ["machine","cores",("\(.machine.cores.p)p+\(.machine.cores.e)e, gpu \(.machine.cores.gpu)")],
     ["machine","memory_gib",(.machine.memory_gib | tostring)], ["machine","storage_gb",(.machine.storage_gb | tostring)],
     ["machine","arch",.machine.arch],
     ["os","version",.os.version + " (" + .os.build + ")"], ["os","kernel",.os.kernel],
     ["posture","filevault",post(.posture.filevault)], ["posture","sip",post(.posture.sip)],
     ["posture","authenticated_root",post(.posture.authenticated_root)], ["posture","gatekeeper",post(.posture.gatekeeper)],
     ["posture","firewall",post(.posture.firewall)], ["posture","firewall_stealth",post(.posture.firewall_stealth)],
     ["posture","mdm_enrolled",post(.posture.mdm_enrolled)],
     ["patch","xprotect_version",(.patch.xprotect_version | tostring)], ["patch","pending_updates",(.patch.pending_updates | tostring)],
     ["patch","last_check_at",.patch.last_check_at],
     ["result","status",.result.status], ["result","counts",("pass \(.result.pass) · warn \(.result.warn) · fail \(.result.fail) · unverified \(.result.unverified) · info \(.result.info)")]
    ) | [.[] | tostring] | "| \(.[0]) | \(.[1]) | \(.[2] | gsub("\\|"; "\\\\|")) |"' "$REPORT_JSON"

  echo
  echo "ACTIONS — what needs changing now (critical first)"
  if [ "$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.status=="fail" or .status=="warn") | select((.id as $i | $acc | index($i)) == null)] | length' "$json")" -eq 0 ]; then
    echo "  nothing to do."
  else
    actions
  fi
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
  rows '^(SRV|CFG)-' all

  if [ -n "$prev" ] && [ -f "$prev" ]; then
    echo
    echo "CHANGED SINCE $(basename "$prev" .json | sed 's/^checks-//; s/^\(....-..-..\)-\(..\)\(..\)$/\1 \2:\3/')"
    out=$(delta)
    if [ -z "$out" ]; then echo "  nothing changed"; else echo "$out"; fi
  fi

  echo
  echo "HARDENING CHECKLIST — owner progress in local/hardening-and-maintenance.md"
  echo "| Phase | Progress |"
  echo "|---|---|"
  checklist

  acc_count=$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.id as $i | $acc | index($i))] | length' "$json" 2>/dev/null || echo 0)
  if [ "${acc_count:-0}" -gt 0 ]; then
    echo
    echo "ACCEPTED RISKS — $ACCEPTED ($acc_count)"
    accepted_list
  fi

} >"$TMP"

# ---- write the configured formats + the stable latest.* aliases ----
# reports/ keeps the .md (audit trail) and the .json (machine basis); every .html page
# lives in html/ together with the docs, so the report can link to index.html.
FORMATS=$(cfg '.report.formats | join(",")' 'md,html')
stamp="status-$(date +%Y-%m-%d-%H%M)"
mdfile="reports/$stamp.md"
htmlfile=""
cp "$TMP" "$mdfile" || exit 3          # md is the primary format, always written
case ",$FORMATS," in
  *,html,*)
    mkdir -p html || exit 3
    if REPORT_THEME="$(cfg '.report.theme' auto)" bin/report-html.sh "$mdfile" "html/$stamp.html" >/dev/null 2>&1; then
      htmlfile="html/$stamp.html"
    else
      htmlfile=""
    fi ;;
esac
cp "$mdfile" reports/latest.md || exit 3
[ -n "$htmlfile" ] && cp "$htmlfile" html/latest.html

# The site: index + one page per doc. The report links to it, so it must exist and be
# current; a failure here never fails the report (housekeeping, not a check).
if [ -x bin/build-html.sh ]; then
  bin/build-html.sh --quiet >/dev/null 2>&1 || true   # index.html lists what is on disk
fi

# GFS rotation of the generated reports (docs: bin/retention.sh). Failure here must
# never fail the report: it is housekeeping, not a check.
if [ "$(cfg_bool '.retention.enabled' true)" = true ] && [ -x bin/retention.sh ]; then
  bin/retention.sh --quiet >/dev/null 2>&1 || true
fi

if [ "$quiet" -eq 1 ]; then
  # REQ-RPT-06: exactly one line — the .md path. run.command feeds this to Vibe as an
  # @-mention; printing the .html too made that consumer's [ -f "$md" ] fail.
  echo "$mdfile"
else
  cat "$TMP"
  echo
  echo "  saved to: $mdfile${htmlfile:+ and $htmlfile}"
  echo "  site: html/index.html (every page)  ·  aliases: reports/latest.md${htmlfile:+, html/latest.html}"
fi

fails=$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.status=="fail") | select((.id as $i | $acc | index($i)) == null)] | length' "$json" 2>/dev/null)
warns=$(jq -r --argjson acc "$acc_json" '[.checks[] | select(.status=="warn") | select((.id as $i | $acc | index($i)) == null)] | length' "$json" 2>/dev/null)
# Guard the exit contract: a jq failure here would compare an empty string and, worse,
# report green. Refuse to guess.
case "${fails:-}" in ''|*[!0-9]*) echo "status-report: could not count failures in $json" >&2; exit 3 ;; esac
case "${warns:-}" in ''|*[!0-9]*) echo "status-report: could not count warnings in $json" >&2; exit 3 ;; esac
[ "$fails" -gt 0 ] && exit 2
[ "$warns" -gt 0 ] && exit 1
exit 0
