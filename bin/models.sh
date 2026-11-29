#!/bin/bash
# models.sh — the models this Vibe build actually offers, and a cheap probe.
#
# Why: "which model runs stage 2" is a cost decision, and a hardcoded list rots.
# The CLI caches its catalogue at ~/.vibe/model_catalog_cache.json, so that file
# is the source of truth; if it is missing, we fall back to the configured model
# and say so instead of inventing names.
#
# Usage:
#   bin/models.sh list        # numbered list: id, label, context, reasoning levels
#   bin/models.sh ids         # one id per line
#   bin/models.sh current     # the configured stage-2 model
#   bin/models.sh check <id>  # one tiny call; exit 0 if the model answers
#
# Exit: 0 ok, 1 not available/failed, 3 could not read the catalogue.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/bin/lib-config.sh"
CATALOGUE="${MYMAC_MODEL_CATALOGUE:-$HOME/.vibe/model_catalog_cache.json}"

catalogue_models() {          # JSON array of model objects, or empty
  [ -f "$CATALOGUE" ] || { printf '[]'; return 0; }
  # the cache is a map of hash -> {payload: {models: [...]}}; collect every copy
  # two cache generations can hold the same catalogue: keep one copy per id
  jq '[.[] | .payload.models? // empty | .[]] | unique_by(.id)' \
    "$CATALOGUE" 2>/dev/null || printf '[]'
}

cmd_list() {
  local j
  j=$(catalogue_models)
  if [ "$(printf '%s' "$j" | jq 'length')" = "0" ]; then
    echo "models: no catalogue at $CATALOGUE — is vibe installed?" >&2
    return 3
  fi
  printf '%s' "$j" | jq -r '
    [.[] | select(.id != null)]
    | sort_by(.publisher // "", .id)
    | to_entries[]
    | .key as $n | .value as $m
    | "\($n + 1). \($m.id)\t\($m.label // "")\t\($m.max_context_length // 0)\t"
      + (($m.parameters.reasoning // []) | join("/"))
      + (if $m.recommended then "  *recommended" else "" end)
  '
}

cmd_ids() { catalogue_models | jq -r '.[] | select(.id != null) | .id'; }

cmd_current() { cfg '.agent.model' 'deepseek-v4-1-flash-1017'; }

# One tiny call. Costs a few tokens and answers "does this model work here",
# which is the only question an installer can honestly ask.
cmd_check() {
  local id="${1:-}"
  [ -n "$id" ] || { echo "usage: models.sh check <id>" >&2; return 64; }
  command -v vibe >/dev/null 2>&1 || { echo "models: no vibe on PATH" >&2; return 3; }
  local out
  out=$(vibe --model "$id" --thinking off --max-turns 1 --max-tokens 4000 \
          --enabled-tools read_file -p 'Reply with exactly: ok' --output text \
          --workdir "$ROOT" 2>&1 | tail -1)
  case "$out" in
    *ok*) return 0 ;;
    *) echo "models: $id did not answer ($out)" >&2; return 1 ;;
  esac
}

case "${1:-list}" in
  list)    cmd_list ;;
  ids)     cmd_ids ;;
  current) cmd_current ;;
  check)   shift; cmd_check "$@" ;;
  *) echo "usage: models.sh [list|ids|current|check <id>]" >&2; exit 64 ;;
esac
