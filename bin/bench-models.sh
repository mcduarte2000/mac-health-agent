#!/bin/bash
# bench-models.sh — run stage 2 once per model on identical input, so "which model
# runs the analysis by default" is a measurement instead of an opinion.
#
# Why this exists: docs/daily-agent.md §12 publishes a per-model cost table. Retyped
# by hand it rots the moment a model is added, and the numbers are only comparable
# if every model sees the same checks JSON, the same prompt, the same token budget
# and the same tool list. This script guarantees that and prints the table.
#
# Usage:
#   bin/bench-models.sh                    # every model the CLI offers
#   bin/bench-models.sh --models a,b,c     # a subset (ids from bin/models.sh ids)
#   bin/bench-models.sh --checks <json>    # pin the stage-1 input instead of measuring
#   bin/bench-models.sh --note "after X"   # label the summary file
#   bin/bench-models.sh --thinking off     # force one reasoning level (default: the
#                                          # cheapest the catalogue lists for each)
#   bin/bench-models.sh --dry-run          # print each command, spend nothing
#
# What it does per model: deletes the day's report so the artefact test is real,
# invokes vibe exactly as bin/daily-run.sh does (same prompt, tools, turns, token
# budget, time limit), copies the report it wrote to local/quality/<model>.md, and
# scores that report with bin/score-report.sh. local/ is gitignored: outputs are
# per-machine data, the table in §12 is the record.
#
# Thinking level: models differ, and a level a model does not accept is an HTTP 400
# mid-benchmark. The catalogue's own list is the source, cheapest first, with a
# fallback probe when a model rejects it anyway.
#
# Exit: 0 every model produced a scored report, 1 some model failed, 3 could not run.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 3
source "$ROOT/bin/lib-config.sh"

OUT="$ROOT/local/quality"
CHECKS=""
MODELS=""
NOTE=""
DRY=0
FORCE_THINKING=""
TURNS="$(cfg '.agent.maxTurns' 15)"
TOKENS="$(cfg '.agent.maxTokens' 400000)"
TIME_LIMIT="$(cfg '.agent.timeLimitSec' 900)"
TOOLS="$(cfg '.agent.tools | join(" ")' 'read_file write_file bash connector_web_search_web_search')"
PROMPT="$ROOT/prompts/daily-agent.md"

while [ $# -gt 0 ]; do
  case "$1" in
    --models)  MODELS="${2:-}"; shift 2 ;;
    --checks)  CHECKS="${2:-}"; shift 2 ;;
    --turns)   TURNS="${2:-}"; shift 2 ;;
    --tokens)  TOKENS="${2:-}"; shift 2 ;;
    --note)    NOTE="${2:-}"; shift 2 ;;
    --thinking) FORCE_THINKING="${2:-}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,28p' "$0"; exit 0 ;;
    *) echo "bench-models: unknown argument $1" >&2; exit 64 ;;
  esac
done

command -v vibe >/dev/null 2>&1 || { echo "bench-models: no vibe on PATH" >&2; exit 3; }
[ -f "$PROMPT" ] || { echo "bench-models: prompt not found: $PROMPT" >&2; exit 3; }
mkdir -p "$OUT" || exit 3

if [ -z "$MODELS" ]; then
  MODELS=$(bin/models.sh ids | tr '\n' ' ')
fi
[ -n "$MODELS" ] || { echo "bench-models: no models (bin/models.sh ids is empty)" >&2; exit 3; }

# The catalogue's reasoning levels for one model, in the order the model lists them.
levels_of() {  # $1 = model id
  bin/models.sh list 2>/dev/null | awk -F'\t' -v id="$1" '$1 ~ ("\\. " id "$") {print $4}' | head -1
}

# Cheapest level the model accepts. Order matters: "off" is what an unattended run
# wants, "none" is the same idea under another name, "low" is the floor when a model
# has no zero setting. Empty result = the model has no reasoning knob at all.
pick_thinking() {  # $1 = model id
  local have lvl
  have=" $(levels_of "$1" | tr '/' ' ') "
  case "$have" in "  ") printf 'off'; return 0 ;; esac
  for lvl in off none low medium high max; do
    case "$have" in *" $lvl "*) printf '%s' "$lvl"; return 0 ;; esac
  done
  printf 'off'
}

# ---- identical input for every model ------------------------------------------
if [ -z "$CHECKS" ]; then
  if [ "$DRY" -eq 1 ]; then
    CHECKS="(fresh stage-1 measurement)"
  else
    echo "bench-models: measuring stage 1 once so every model sees the same data"
    bin/daily-check.sh --quiet >/dev/null 2>&1
    CHECKS=$(ls -t reports/checks-*.json 2>/dev/null | head -1)
    [ -n "$CHECKS" ] || { echo "bench-models: stage 1 produced no checks JSON" >&2; exit 3; }
    cp "$CHECKS" "$OUT/bench-checks.json" || exit 3
    CHECKS="$OUT/bench-checks.json"
  fi
fi
[ "$DRY" -eq 1 ] || [ -f "$CHECKS" ] || { echo "bench-models: no such checks file: $CHECKS" >&2; exit 3; }

TODAY_REPORT="$ROOT/reports/$(date +%Y-%m-%d).md"
STAMP=$(date +%Y-%m-%d-%H%M)
SUMMARY="$OUT/bench-$STAMP.tsv"
: >"$SUMMARY"

# The checkout path can contain a space, and this one does, so the arguments must
# stay an array: word-splitting a string turns a path fragment into a second
# positional prompt and vibe refuses to start. bin/daily-run.sh builds its array
# the same way — this is not a style preference, it is a bug that cost a run.
build_args() {  # $1 = model, $2 = thinking -> sets ARGS
  local t
  ARGS=(--prompt-file "$PROMPT"
        --workdir "$ROOT"
        --trust
        --output text
        --approval-policy auto-approve
        --thinking "$2"
        --max-turns "$TURNS"
        --max-tokens "$TOKENS"
        --time-limit "$TIME_LIMIT"
        --output-dir "$OUT/bench-export"
        --model "$1")
  for t in $TOOLS; do ARGS+=(--enabled-tools "$t"); done
}

run_one() {  # $1 = model; prints one TSV row
  local model="$1" thinking wall start end rc score tokens_in tokens_out cached total uncached note
  thinking="${FORCE_THINKING:-$(pick_thinking "$model")}"

  if [ "$DRY" -eq 1 ]; then
    build_args "$model" "$thinking"
    printf '%s\t%s\t%s\n' "$model" "$thinking" "${ARGS[*]}"
    return 0
  fi

  rm -f "$TODAY_REPORT"
  mkdir -p "$OUT/bench-export" && rm -f "$OUT/bench-export/export.json"

  start=$(date +%s)
  build_args "$model" "$thinking"
  vibe "${ARGS[@]}" >"$OUT/bench-$model.log" 2>&1
  rc=$?
  # A model that rejects the thinking level answers 400 before it does any work:
  # retry once on the other spellings rather than lose the row.
  if [ "$rc" -ne 0 ] && grep -qi 'reasoning_effort' "$OUT/bench-$model.log" 2>/dev/null; then
    local alt
    for alt in off none low; do
      [ "$alt" = "$thinking" ] && continue
      start=$(date +%s)
      build_args "$model" "$alt"
      vibe "${ARGS[@]}" >"$OUT/bench-$model.log" 2>&1
      rc=$?
      thinking="$alt"
      [ "$rc" -eq 0 ] && break
    done
  fi
  end=$(date +%s)
  wall=$(( end - start ))

  if [ -f "$OUT/bench-export/export.json" ]; then
    tokens_in=$(jq -r '.usage.input_tokens // 0' "$OUT/bench-export/export.json")
    tokens_out=$(jq -r '.usage.output_tokens // 0' "$OUT/bench-export/export.json")
    cached=$(jq -r '.usage.cached_input_tokens // 0' "$OUT/bench-export/export.json")
    total=$(jq -r '.usage.total_tokens // 0' "$OUT/bench-export/export.json")
    cp "$OUT/bench-export/export.json" "$OUT/$model.export.json" 2>/dev/null || true
  else
    tokens_in=0; tokens_out=0; cached=0; total=0
  fi
  uncached=$(( total - cached ))
  [ "$uncached" -lt 0 ] && uncached=0

  # The artefact is the contract (docs/daily-agent.md §10): exit 0 with no report is
  # a failure, and it is the failure that matters most for a model comparison.
  note="ok"
  score="-"
  if [ -f "$TODAY_REPORT" ]; then
    cp "$TODAY_REPORT" "$OUT/$model.md" || note="copy-failed"
    score=$(bin/score-report.sh "$OUT/$model.md" "$CHECKS" --json 2>/dev/null \
      | jq -r '.score // "-"' 2>/dev/null)
    [ -n "$score" ] || score="-"
  else
    note="no-report"
    [ "$rc" -eq 0 ] && note="no-report-despite-exit-0"
  fi
  [ "$rc" -ne 0 ] && [ "$note" = "ok" ] && note="exit-$rc"
  if [ "$note" = "no-report" ] || [ "$note" = "no-report-despite-exit-0" ]; then
    local why
    why=$(grep -m1 -iE 'error|denied|not supported|invalid' "$OUT/bench-$model.log" 2>/dev/null | cut -c1-60)
    [ -n "$why" ] && note="$note: $why"
  fi

  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$model" "$thinking" "$wall" "$tokens_in" "$tokens_out" "$cached" "$total" \
    "$uncached" "$score" "$note"
}

printf 'model\tthinking\twall_s\n' >/dev/null   # header goes to stdout only

if [ "$DRY" -eq 1 ]; then
  echo "model	thinking	command"
  for m in $MODELS; do run_one "$m"; done
  exit 0
fi

echo "model	thinking	wall_s	in	out	cached	total	uncached	score	note"
failed=0
for m in $MODELS; do
  row=$(run_one "$m")
  printf '%s\n' "$row" | tee -a "$SUMMARY"
  case "$row" in
    *$'\t'"ok"|*$'\t'"ok") : ;;
    *) failed=$((failed + 1)) ;;
  esac
done

{
  echo "# bench $STAMP${NOTE:+ — $NOTE}"
  echo
  echo "input: $(basename "$CHECKS") · prompt prompts/daily-agent.md · turns $TURNS · tokens $TOKENS · tools: $TOOLS"
  echo
  printf '| model | thinking | wall | in | out | cached | total | uncached | pct cached | score | note |\n'
  printf '|---|---|---|---|---|---|---|---|---|---|---|\n'
  while IFS=$'\t' read -r model thinking wall tin tout cached total uncached score note; do
    pct="-"
    [ "$total" -gt 0 ] 2>/dev/null && pct=$(awk -v c="$cached" -v t="$total" 'BEGIN{printf "%.0f%%", (c*100)/t}')
    printf '| `%s` | %s | %ss | %s | %s | %s | %s | %s | %s | %s | %s |\n' \
      "$model" "$thinking" "$wall" "$tin" "$tout" "$cached" "$total" "$uncached" "$pct" "$score" "$note"
  done <"$SUMMARY"
} >"$OUT/bench-$STAMP.md"

echo
echo "bench-models: wrote $OUT/bench-$STAMP.md ($(wc -l <"$SUMMARY" | tr -d ' ') models, $failed not clean)"
[ "$failed" -eq 0 ] || exit 1
exit 0
