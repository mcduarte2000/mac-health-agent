#!/usr/bin/env bash
# theme.sh — switch the palette of every page in html/ and remember the choice.
#
# The pages are deliberately JavaScript-free, so a theme is decided when the page is
# rendered: this script saves the choice in config.json → "report"."theme" and
# re-renders the report page, the docs and the index with it. That is what makes the
# choice hold across pages, and across later runs (status-report.sh reads the same key).
#
#   bin/theme.sh d          # dark      (also: dark)
#   bin/theme.sh l          # light     (also: light)
#   bin/theme.sh a          # auto      (also: auto, or no letter at all in the menu)
#   bin/theme.sh            # print the current theme and the palette rendered now
#   bin/theme.sh d --no-save  # re-render once, leave config.json alone
#
# auto = light from 07:00 to 18:59 and dark otherwise, decided from the hour at render
# time; a later run re-decides, so the pages keep following the day.
#
# Also settable by hand: config.json → "report": {"theme": "dark"}.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64
source "$ROOT/bin/lib-config.sh" 2>/dev/null || true

SAVE=1
THEME=""
for arg in "$@"; do
  case "$arg" in
    --no-save) SAVE=0 ;;
    l|L|light)  THEME=light ;;
    d|D|dark)   THEME=dark ;;
    a|A|auto)   THEME=auto ;;
    -h|--help)  sed -n '2,20p' "$0"; exit 0 ;;
    *)          echo "usage: theme.sh [l|lite|light|d|dark|a|auto] [--no-save]" >&2; exit 64 ;;
  esac
done

cfg_theme="$(cfg '.report.theme' auto)"
if [ -z "$THEME" ]; then
  now="?"
  [ -f html/latest.html ] && now=$(grep -o 'data-palette="[a-z]*"' html/latest.html | head -1 | cut -d'"' -f2)
  echo "theme: config=$(printf '%s' "$cfg_theme") · rendered palette in html/latest.html=${now:-none yet}"
  case "$cfg_theme" in
    auto) echo "  auto = light 07:00-18:59, dark otherwise (decided at render time)" ;;
  esac
  echo "  usage: bin/theme.sh l|d|a   (light / dark / auto, saved in config.json)"
  exit 0
fi

if [ "$SAVE" -eq 1 ]; then
  if [ ! -f config.json ]; then
    cp config.example.json config.json 2>/dev/null || {
      echo "theme: no config.json and no config.example.json to copy" >&2; exit 3; }
  fi
  tmpc="$(mktemp -t cfgtheme)" || exit 3
  if jq --arg t "$THEME" '.report.theme = $t' config.json >"$tmpc" 2>/dev/null; then
    mv "$tmpc" config.json
  else
    rm -f "$tmpc"
    echo "theme: config.json is not valid JSON — left untouched" >&2
    exit 3
  fi
fi

[ -f reports/latest.md ] || {
  echo "theme: no reports/latest.md yet — run ./run.command status first" >&2; exit 3; }
mkdir -p html || exit 3
REPORT_THEME="$THEME" bin/report-html.sh reports/latest.md html/latest.html || exit 3
# the doc pages and the index carry the same palette, so re-render them too
REPORT_THEME="$THEME" bin/build-html.sh --quiet >/dev/null 2>&1 || true

saved="re-rendered only (--no-save)"
[ "$SAVE" -eq 1 ] && saved="saved to config.json → report.theme"
echo "theme: $THEME — $saved; every page in html/ re-rendered (report, docs, index)"
[ "$THEME" = auto ] && echo "  auto = light 07:00-18:59, dark otherwise (decided at render time)"
exit 0
