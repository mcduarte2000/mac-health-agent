#!/bin/bash
# lib-config.sh — shared configuration loading for the health agent.
#
# Not executed on its own: scripts `source` it after defining nothing at all; the lib
# finds the repo root itself. Resolution order for every value:
#
#     environment variable  >  config.json  >  built-in default
#
# config.json is gitignored (it is per-machine); config.example.json is the commented
# template that ships. JSON comments are carried in reserved "_comment" keys, which jq
# ignores when reading real values, so the file stays both human- and machine-readable.
#
# Usage:
#   source "$ROOT/bin/lib-config.sh"
#   model=$(cfg '.agent.model' 'mistral-medium-3.5')          # string value or default
#   tools=$(cfg '.agent.tools | join(" ")' 'read_file …')      # arrays joined for the shell
#   if [ "$(cfg_bool '.agent.skipAgent' false)" = true ]; then …

CFG_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CFG_FILE="${MYMAC_CONFIG:-$CFG_ROOT/config.json}"

# cfg <jq-filter> <default> — print the configured value, or the default.
cfg() {
  local v=""
  if [ -f "$CFG_FILE" ]; then
    v=$(jq -r "$1 // empty" "$CFG_FILE" 2>/dev/null) || v=""
  fi
  if [ -n "$v" ] && [ "$v" != "null" ]; then
    printf '%s' "$v"
  else
    printf '%s' "$2"
  fi
}

# cfg_bool <jq-filter> <default true|false> — booleans survive the string round-trip.
cfg_bool() {
  local v="unset"
  if [ -f "$CFG_FILE" ]; then
    v=$(jq -r "$1 // empty" "$CFG_FILE" 2>/dev/null) || v="unset"
  fi
  case "$v" in
    true)  echo true ;;
    false) echo false ;;
    *)     echo "$2" ;;
  esac
}

# cfg_valid — exit 0 if config.json is absent or parses as JSON.
cfg_valid() {
  if [ -f "$CFG_FILE" ]; then
    jq -e . "$CFG_FILE" >/dev/null 2>&1
  else
    return 0
  fi
}

# board_code — this Mac's platform code (J293AP, K114cAP, VMA2MACOSAP…): the
# identifier Apple's asset catalog and the SOFA feed use to scope a build, and the
# supported software, to a hardware family. Shared by every unit of the model —
# not a serial, not a UUID. Prints nothing when it cannot be read, and callers
# must treat that as unknown rather than guess.
board_code() {
  ioreg -rd2 -c IOPlatformExpertDevice 2>/dev/null \
    | sed -n 's/^+-o \([A-Za-z][0-9A-Za-z]*AP\) .*/\1/p' | head -1
}
