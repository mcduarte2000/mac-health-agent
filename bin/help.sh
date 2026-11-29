#!/bin/bash
# help.sh — open the project documentation in the browser.
#
# Renders README.md to reports/help.html with bin/render-md.sh (one file, no
# JavaScript, same design tokens as the report) and opens it. Also prints the
# action list, so the same command is useful in a terminal without a browser.
#
# Usage: bin/help.sh [--render-only] [--print-path] [--quiet] [file.md]
#   --render-only   write the HTML, do not open it (status-report.sh does this so
#                   the report's README link always resolves)
#   --print-path    print the HTML path instead of opening it
# Exit: 0 ok, 3 could not render, 64 usage error.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64

RENDER_ONLY=0; PRINT_PATH=0; QUIET=0; SRC=""
for arg in "$@"; do
  case "$arg" in
    --render-only) RENDER_ONLY=1 ;;
    --print-path)  PRINT_PATH=1 ;;
    --quiet)       QUIET=1 ;;
    -h|--help)     sed -n '2,14p' "$0"; exit 0 ;;
    *)             SRC="$arg" ;;
  esac
done
[ -n "$SRC" ] || SRC="README.md"
[ -f "$SRC" ] || { echo "help: $SRC not found" >&2; exit 3; }

BOOK="reports/help.html"
mkdir -p reports || exit 3
bin/render-md.sh "$SRC" "$BOOK" >/dev/null 2>&1 || { echo "help: could not render $SRC" >&2; exit 3; }

if [ "$RENDER_ONLY" -eq 1 ]; then
  [ "$QUIET" -eq 1 ] || echo "$BOOK"
  exit 0
fi

if [ "$PRINT_PATH" -eq 1 ] || [ ! -t 0 ]; then
  echo "$BOOK"
  exit 0
fi

echo "▶ Help — the README, rendered for the browser"
echo "  $BOOK"
open "$BOOK" 2>/dev/null || { echo "  could not open a browser; open $BOOK yourself" >&2; exit 3; }
echo
echo "  Actions (same as ./run.command <action>):"
sed -n 's/^#   \.\/run\.command \([a-z]*\)  *# */    \1 — /p' run.command
