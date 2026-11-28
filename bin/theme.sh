#!/usr/bin/env bash
# theme.sh — switch the background theme of the latest HTML report.
#
# The report HTML is deliberately JavaScript-free, so "toggling" = re-rendering
# reports/latest.md → reports/latest.html with a forced palette:
#   bin/theme.sh dark    # force dark background
#   bin/theme.sh light   # force light background
#   bin/theme.sh auto    # follow the OS appearance (default)
#   bin/theme.sh         # print the current theme
# Also configurable permanently: config.json → "report": {"theme": "dark"}.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64
source "$ROOT/bin/lib-config.sh" 2>/dev/null || true

THEME="${1:-}"
if [ -z "$THEME" ]; then
  cur=$(grep -o 'theme=[a-z]*' reports/latest.html 2>/dev/null | head -1 | cut -d= -f2)
  echo "current theme: ${cur:-auto} (config: $(cfg '.report.theme' auto)) — usage: bin/theme.sh light|dark|auto"
  exit 0
fi
case "$THEME" in light|dark|auto) ;; *) echo "usage: bin/theme.sh light|dark|auto" >&2; exit 64 ;; esac

[ -f reports/latest.md ] || { echo "theme: no reports/latest.md yet — run ./run.command status first" >&2; exit 3; }
REPORT_THEME="$THEME" bin/report-html.sh reports/latest.md reports/latest.html || exit 3
echo "theme: reports/latest.html re-rendered with theme=$THEME"
