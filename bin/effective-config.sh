#!/bin/bash
# effective-config.sh — print the configuration the scripts will actually use, after
# applying the precedence environment variable > config.json > built-in default.
#
# Usage: bin/effective-config.sh        (exit 0 ok, 1 config.json is invalid JSON)
# Set MYMAC_CONFIG=/path/to/other.json to inspect a different file.
#
# The file contains no secrets by design (model aliases, URLs, budgets) — never add any.

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/bin/lib-config.sh"

if ! cfg_valid; then
  echo "config: $CFG_FILE is not valid JSON — fix it or delete it to use defaults." >&2
  jq . "$CFG_FILE" 2>&1 | head -3 >&2
  exit 1
fi

[ -f "$CFG_FILE" ] && src="config file: $CFG_FILE" || src="no config.json — built-in defaults (copy config.example.json to config.json)"

echo "# Effective configuration"
echo "# source: $src"
echo "# precedence: environment variable > config.json > built-in default"
echo
printf '%-28s %s\n' "sofa.url"            "$(cfg '.sofa.url' 'https://sofafeed.macadmins.io/v2/macos_data_feed.json')"
printf '%-28s %s\n' "sofa.timeoutSec"     "$(cfg '.sofa.timeoutSec' 12)"
printf '%-28s %s\n' "checks.skip"         "$(cfg '.checks.skip | join(", ")' '(none)')"
printf '%-28s %s\n' "report.scoreWeights" "pass=$(cfg '.report.scoreWeights.pass' 1) warn=$(cfg '.report.scoreWeights.warn' 0.6) unverified=$(cfg '.report.scoreWeights.unverified' 0.4)"
printf '%-28s %s\n' "report.maxActionRows" "$(cfg '.report.maxActionRows' 20)"
printf '%-28s %s\n' "report.formats"       "$(cfg '.report.formats | join(", ")' 'md, html')"
printf '%-28s %s\n' "report.theme"         "$(cfg '.report.theme' 'auto (OS)')"
printf '%-28s %s\n' "agent.model"          "${MYMAC_AGENT_MODEL:-$(cfg '.agent.model' 'deepseek-v4-1-flash-1017')}"
printf '%-28s %s\n' "agent.thinking"       "${MYMAC_AGENT_THINKING:-$(cfg '.agent.thinking' 'low')}"
printf '%-28s %s\n' "agent.tools"          "${MYMAC_AGENT_TOOLS:-$(cfg '.agent.tools | join(" ")' 'read_file write_file bash web_search')}"
printf '%-28s %s\n' "agent.maxTurns"       "${MYMAC_AGENT_MAX_TURNS:-$(cfg '.agent.maxTurns' 15)}"
printf '%-28s %s\n' "agent.maxTokens"      "${MYMAC_AGENT_MAX_TOKENS:-$(cfg '.agent.maxTokens' 400000)}"
printf '%-28s %s\n' "agent.timeLimitSec"   "$(cfg '.agent.timeLimitSec' 900)"
printf '%-28s %s\n' "agent.skipAgent"      "${MYMAC_SKIP_AGENT:-$(cfg_bool '.agent.skipAgent' false)}"
printf '%-28s %s\n' "notify.title"         "$(cfg '.notify.title' 'Mac health agent')"
printf '%-28s %s\n' "notify.quietHours"    "$(cfg '.notify.quietHours.start' '23:00')–$(cfg '.notify.quietHours.end' '07:00') except $(cfg '.notify.quietHoursExcept | join(", ")' 'P0')"
printf '%-28s %s\n' "schedule"             "$(cfg '.schedule.hour' 8):$(printf '%02d' "$(cfg '.schedule.minute' 0)")"
