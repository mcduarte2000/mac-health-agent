#!/bin/bash
# daily-run.sh — the scheduled entry point for the daily health agent.
#
# Two stages, one log (docs/daily-agent.md §0 and §12):
#   stage 1  bin/daily-check.sh            deterministic, read-only, ~20 s
#   stage 2  vibe -p prompts/daily-agent.md  judgement + research, bounded
#
# Usage:
#   bin/daily-run.sh              # both stages
#   bin/daily-run.sh --no-agent   # stage 1 only (safe, free, useful for testing)
#
# Stage 2 is tuned for cost, because it runs unattended:
#   All stage-2 knobs can also live in config.json (see config.example.json, section
#   "agent"): env var > config.json > built-in default. MYMAC_AGENT_MODEL etc. still win.
#   MYMAC_AGENT_THINKING  thinking level, default "low" — the cheapest level the
#                         default model (zai-glm-5-3-flash) accepts; it has no "off"
#                         It must be a level the chosen model accepts: deepseek takes
#                         off/low/high/max, mistral-large low/medium/high,
#                         mistral-medium off/high — "low" there is a HTTP 400
#   MYMAC_AGENT_TOOLS     tools it may use, default "read_file write_file bash
#                         connector_web_search_web_search". A name the build does not
#                         expose is dropped with a warning, so the agent believes it
#                         has a capability it does not have
#                         Tool schemas are sent on every request, so a short list is a
#                         direct input-token saving; it also keeps skills, subagents,
#                         cron and ask-user-question out of an unattended run.
#   MYMAC_AGENT_MAX_TURNS   default 15
#   MYMAC_AGENT_MAX_TOKENS  cumulative budget for the whole run, default 400000.
#                         Measured: ~20k tokens per request (context + tool schemas
#                         are resent every turn), so 60k died at the second turn
#   MYMAC_VIBE_ARGS         full override of the stage-2 arguments
#   MYMAC_SKIP_AGENT=1      same as --no-agent
#
# Exit: stage-1 code if stage 2 is skipped, otherwise stage-2 code.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/bin/lib-config.sh"
mkdir -p "$ROOT/logs" "$ROOT/reports" "$ROOT/state" || exit 3
LOG="$ROOT/logs/daily-run.log"
stamp() { date '+%Y-%m-%d %H:%M:%S'; }

skip_agent=0
[ "${1:-}" = "--no-agent" ] && skip_agent=1
[ "${MYMAC_SKIP_AGENT:-0}" = "1" ] && skip_agent=1
[ "$(cfg_bool '.agent.skipAgent' false)" = true ] && skip_agent=1

# Precedence for every knob: environment variable > config.json > built-in default.
AGENT_MODEL="${MYMAC_AGENT_MODEL:-$(cfg '.agent.model' 'zai-glm-5-3-flash')}"
AGENT_THINKING="${MYMAC_AGENT_THINKING:-$(cfg '.agent.thinking' 'low')}"
AGENT_TOOLS_DEFAULT="$(cfg '.agent.tools | join(" ")' 'read_file write_file bash connector_web_search_web_search')"
AGENT_MAX_TURNS="${MYMAC_AGENT_MAX_TURNS:-$(cfg '.agent.maxTurns' 15)}"
AGENT_MAX_TOKENS="${MYMAC_AGENT_MAX_TOKENS:-$(cfg '.agent.maxTokens' 400000)}"
AGENT_TIME_LIMIT="$(cfg '.agent.timeLimitSec' 900)"

echo "=== run $(stamp) ===" >>"$LOG"

# Record the run for bin/schedule.sh due. The two cadences are tracked
# separately: a checks-only run satisfies the checks window and leaves the agent
# window owed, and a failed stage 2 keeps the agent owing a retry while the
# checks it did complete still count. A manual run counts exactly like a
# scheduled one.
record_run() {                 # $1 = ok | checks-only | failed
  local f="$ROOT/state/last-run.json" d w m tmp base
  d=$(date +%Y-%m-%d)
  w=$(date +%G-W%V)
  m=$(date +%Y-%m)
  tmp="$f.tmp.$$"
  base='{}'
  [ -f "$f" ] && base=$(cat "$f" 2>/dev/null || echo '{}')
  printf '%s' "$base" | jq --arg at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
      --arg d "$d" --arg w "$w" --arg m "$m" --arg st "$1" '
      .at = $at | .status = $st
      | .checks = {date: $d, week: $w, month: $m}
      | (if $st == "ok" then .agent = {date: $d, week: $w, month: $m} else . end)
    ' >"$tmp" 2>/dev/null && mv "$tmp" "$f" ||
    { rm -f "$tmp"; echo "$(stamp) WARN could not write $f" >>"$LOG"; }
}

# ---------------------------------------------------------------- stage 1
"$ROOT/bin/daily-check.sh" --quiet >>"$LOG" 2>&1
rc=$?
echo "$(stamp) stage1 exit=$rc" >>"$LOG"

if [ "$rc" -eq 3 ]; then
  # The script itself could not run — that is a P1 for the owner.
  "$ROOT/bin/notify.sh" "Mac health agent" "P1: the base checks did not run today. See logs/daily-run.log." || true
  echo "$(stamp) stage1 FAILED, notified" >>"$LOG"
  exit 3
fi

report=$(ls -t "$ROOT"/reports/checks-*.json 2>/dev/null | head -1)
echo "$(stamp) report=$report" >>"$LOG"

# Human page of the latest status: reports/latest.md + latest.html (timestamped copies
# too). Never changes this script's exit code — the report is a rendering, not a gate.
"$ROOT/bin/status-report.sh" --no-refresh --quiet >>"$LOG" 2>&1 || true
echo "$(stamp) status page: $(ls -t "$ROOT"/reports/latest.md 2>/dev/null)" >>"$LOG"

if [ "$skip_agent" -eq 1 ]; then
  echo "$(stamp) stage2 skipped (--no-agent)" >>"$LOG"
  record_run checks-only
  exit "$rc"
fi

# ---------------------------------------------------------------- stage 2
if ! command -v vibe >/dev/null 2>&1; then
  echo "$(stamp) stage2 SKIPPED: vibe not installed" >>"$LOG"
  exit "$rc"
fi

# Unattended runs cannot answer an approval prompt, so auto-approve is required. The
# mitigations are the strict prompt (read-only, no sudo, writes confined to reports/,
# state/ and logs/), the token budget and the tool allowlist — not hope.
default_args=(--prompt-file "$ROOT/prompts/daily-agent.md"
              --workdir "$ROOT"
              --trust
              --output text
              --approval-policy auto-approve
              --thinking "$AGENT_THINKING"
              --max-turns "$AGENT_MAX_TURNS"
              --max-tokens "$AGENT_MAX_TOKENS"
              --time-limit "$AGENT_TIME_LIMIT"
              --output-dir "$ROOT/logs/usage")

# A cheap alias for a bounded analysis task instead of the interactive default
# (config.json agent.model, env MYMAC_AGENT_MODEL wins).
default_args+=(--model "$AGENT_MODEL")

for t in ${MYMAC_AGENT_TOOLS:-$AGENT_TOOLS_DEFAULT}; do
  default_args+=(--enabled-tools "$t")
done

# shellcheck disable=SC2206
args=(${MYMAC_VIBE_ARGS:-"${default_args[@]}"})
echo "$(stamp) stage2 start model=$AGENT_MODEL thinking=$AGENT_THINKING config=$CFG_FILE" >>"$LOG"

# Snapshot the tree before the agent speaks: everything it may write is ignored
# by git (reports/, state/, logs/, local/), so any change here means it edited a
# tracked file — which the prompt forbids and which has already happened once.
tree_before=$(git -C "$ROOT" status --porcelain 2>/dev/null | LC_ALL=C sort | md5 2>/dev/null || echo none)

stage2_start=$(date +%s)
vibe "${args[@]}" >>"$LOG" 2>&1
rc2=$?
echo "$(stamp) stage2 exit=$rc2" >>"$LOG"

tree_after=$(git -C "$ROOT" status --porcelain 2>/dev/null | LC_ALL=C sort | md5 2>/dev/null || echo none)
if [ "$tree_before" != "$tree_after" ]; then
  echo "$(stamp) stage2 EDITED TRACKED FILES — see git status; that is outside its brief" >>"$LOG"
  git -C "$ROOT" status --porcelain 2>/dev/null | head -20 >>"$LOG"
  "$ROOT/bin/notify.sh" "Mac health agent" \
    "P1: the analysis changed tracked files. Review git status before the next run." || true
  rc2=2
fi

# The CLI writes logs/usage/export.json on every exit: version, token usage,
# cost, stop reason. Recorded here because "which model is cheaper" is a
# measurement, and a model comparison without numbers is an opinion.
USAGE="$ROOT/logs/usage/export.json"
if [ -f "$USAGE" ]; then
  usage=$(jq -r '"tokens in=\(.usage.input_tokens // "?") out=\(.usage.output_tokens // "?") cached=\(.usage.cached_input_tokens // 0) total=\(.usage.total_tokens // "?") cost_usd=\(.cost_usd // "?") stop=\(.stop_reason // .outcome // "?")"' \
            "$USAGE" 2>/dev/null)
  [ -z "$usage" ] && usage=$(jq -c '.' "$USAGE" 2>/dev/null | cut -c1-300)
  echo "$(stamp) usage model=$AGENT_MODEL $usage" >>"$LOG"
  cp "$USAGE" "$ROOT/logs/usage/last-run.json" 2>/dev/null || true
fi

# Exit 0 is not proof of work. An agent that answers with a plan, or that calls a
# tool this build does not have, exits 0 having written nothing — and a run that
# silently produced no report is worse than one that failed, because the schedule
# then considers the day covered. The contract is the file (§10).
if [ "$rc2" -eq 0 ]; then
  today_report="$ROOT/reports/$(date +%Y-%m-%d).md"
  wrote=0
  if [ -f "$today_report" ]; then
    mtime=$(stat -f %m "$today_report" 2>/dev/null || echo 0)
    [ "$mtime" -ge "$stage2_start" ] && wrote=1
  fi
  if [ "$wrote" -ne 1 ]; then
    echo "$(stamp) stage2 exit 0 but wrote no report: $today_report" >>"$LOG"
    rc2=2
  fi
fi

if [ "$rc2" -ne 0 ]; then
  # Budget exhausted or the run broke. One message, not a stream.
  "$ROOT/bin/notify.sh" "Mac health agent" "P1: today's analysis did not finish (exit $rc2). See logs/daily-run.log." || true
  record_run failed
else
  record_run ok
fi

exit "$rc2"
