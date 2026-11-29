#!/bin/bash
# help.sh — open the project's documentation site in the browser.
#
# Builds html/ (bin/build-html.sh): index.html plus one page per tracked .md, all
# single-file HTML with no JavaScript and the same design tokens as the report. The
# index links every page, including the newest status report, so this is the entry
# point for "what is in here and what does it do". Also prints the action list, so the
# same command is useful in a terminal without a browser.
#
# Usage: bin/help.sh [--render-only] [--print-path] [--quiet] [--page NAME] [file.md]
#   --render-only   build html/, do not open it (status-report.sh does this)
#   --print-path    print the path instead of opening it
#   --page NAME     open one page, e.g. --page help.html (default: index.html)
#   file.md         render just this file (still inside html/)
# Exit: 0 ok, 3 could not render, 64 usage error.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64

RENDER_ONLY=0; PRINT_PATH=0; QUIET=0; SRC=""; PAGE="index.html"
while [ $# -gt 0 ]; do
  case "$1" in
    --render-only) RENDER_ONLY=1 ;;
    --print-path)  PRINT_PATH=1 ;;
    --quiet)       QUIET=1 ;;
    --page)        PAGE="${2:-index.html}"; shift ;;
    -h|--help)     sed -n '2,18p' "$0"; exit 0 ;;
    *)             SRC="$1" ;;
  esac
  shift
done

[ -x bin/build-html.sh ] || { echo "help: bin/build-html.sh missing" >&2; exit 3; }
mkdir -p html || exit 3

if [ -n "$SRC" ]; then
  [ -f "$SRC" ] || { echo "help: $SRC not found" >&2; exit 3; }
  out="html/$(basename "$SRC" .md | tr 'A-Z' 'a-z').html"
  bin/render-md.sh "$SRC" "$out" >/dev/null 2>&1 \
    || { echo "help: could not render $SRC" >&2; exit 3; }
  PAGE="$(basename "$out")"
  bin/build-html.sh --quiet >/dev/null 2>&1 || true
else
  bin/build-html.sh --quiet >/dev/null 2>&1 || { echo "help: could not build html/" >&2; exit 3; }
fi

TARGET="html/$PAGE"
[ -f "$TARGET" ] || { echo "help: $TARGET was not built" >&2; exit 3; }

if [ "$RENDER_ONLY" -eq 1 ]; then
  [ "$QUIET" -eq 1 ] || echo "$TARGET"
  exit 0
fi

if [ "$PRINT_PATH" -eq 1 ] || [ ! -t 0 ]; then
  echo "$TARGET"
  exit 0
fi

echo "▶ Help — every page of this project, rendered for the browser"
echo "  html/index.html   navigation: docs, newest report, archived reports"
echo "  html/help.html    this README"
open "$TARGET" 2>/dev/null || { echo "  could not open a browser; open $TARGET yourself" >&2; exit 3; }
echo
echo "  Actions (same as ./run.command <action>):"
sed -n 's/^#   \.\/run\.command \([a-z]*\)  *# */    \1 — /p' run.command
