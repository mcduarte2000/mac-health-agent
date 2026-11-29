#!/bin/bash
# build-html.sh — build the whole HTML site under html/, with an index page.
#
# One place for every page you read: the docs (every tracked .md), the newest report,
# the archived reports and the stage-2 daily reports. All of it single-file HTML with
# no JavaScript, the same design tokens as the report, and a link back to index.html.
#
#   html/index.html          navigation for everything below
#   html/help.html           README.md — the page the menu's help option opens
#   html/<doc>.html          one page per tracked .md (docs/foo.md → foo.html)
#   html/latest.html         newest status report (written by bin/status-report.sh)
#   html/status-<stamp>.html archived reports (GFS rotation by bin/retention.sh)
#   html/agent-<date>.html   stage-2 daily report (from reports/YYYY-MM-DD.md)
#
# html/ is generated and gitignored: never edit these pages, edit the .md behind them.
#
# Usage: bin/build-html.sh [--quiet] [--print-path] [--dir DIR]
#   --quiet        print nothing (status-report.sh calls it this way)
#   --print-path   print the index path
#   --dir DIR      write somewhere else (the tests use this)
# Exit: 0 ok, 3 could not render, 64 usage error.
set -u
export LC_ALL=C.UTF-8

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64
source "$ROOT/bin/lib-config.sh" 2>/dev/null || true

OUT="html"; QUIET=0; PRINT_PATH=0
while [ $# -gt 0 ]; do
  case "$1" in
    --quiet)      QUIET=1 ;;
    --print-path) PRINT_PATH=1 ;;
    --dir)        OUT="${2:-html}"; shift ;;
    -h|--help)    sed -n '2,21p' "$0"; exit 0 ;;
    *)            echo "usage: build-html.sh [--quiet] [--print-path] [--dir DIR]" >&2; exit 64 ;;
  esac
  shift
done

# An explicit REPORT_THEME wins (bin/theme.sh --no-save uses it for a one-off
# re-render); otherwise the saved choice in config.json decides.
THEME="${REPORT_THEME:-$(cfg '.report.theme' auto)}"
case "$THEME" in light|dark|auto) ;; *) THEME="auto" ;; esac
export REPORT_THEME="$THEME"

[ -x bin/render-md.sh ] || { echo "build-html: bin/render-md.sh missing" >&2; exit 3; }
mkdir -p "$OUT" || exit 3

# Migration: before v1.1.0 the pages were written into reports/. An upgraded install
# must not end up with a second, stale copy of the report or the README, so:
#   html/latest.html, html/help.html, html/index.html  are rebuilt every run -> a
#                                                      leftover in reports/ is dropped
#   html/status-*.html, html/agent-*.html              are the archive -> moved into
#                                                      the site, or dropped when the
#                                                      site already has that page
if [ "$OUT" = "html" ]; then
  for old in reports/*.html; do
    [ -f "$old" ] || continue
    base=$(basename "$old")
    case "$base" in
      latest.html|help.html|index.html) rm -f "$old" ;;
      *) [ -e "html/$base" ] && rm -f "$old" || mv "$old" "html/$base" 2>/dev/null || true ;;
    esac
  done
fi

TMPD="$(mktemp -d -t buildhtml)" || exit 3
trap 'rm -rf "$TMPD"' EXIT
MAPF="$TMPD/map.json"
ORDER="$TMPD/order.tsv"

# --- 1. which sources, and the page name each one gets ------------------------
if ! git ls-files '*.md' >"$TMPD/list" 2>/dev/null || [ ! -s "$TMPD/list" ]; then
  find . -name '*.md' -not -path './.git/*' -not -path "./$OUT/*" 2>/dev/null \
    | sed 's|^\./||' | sort >"$TMPD/list"
fi

cat >"$TMPD/map.py" <<'PYEOF'
import json, os, sys, pathlib

listf, mapf, orderf = sys.argv[1], sys.argv[2], sys.argv[3]
special = {'README.md': 'help.html', 'AGENTS.md': 'agents.html',
           'CONTRIBUTING.md': 'contributing.html', 'ATTRIBUTIONS.md': 'attributions.html'}
reserved = {'index.html', 'latest.html', 'help.html'}

def title_of(rel):
    try:
        for ln in pathlib.Path(rel).read_text(encoding='utf-8', errors='replace').splitlines():
            if ln.startswith('# '):
                return ln[2:].strip()
    except OSError:
        pass
    return os.path.basename(rel)

files = [l.strip() for l in open(listf, encoding='utf-8').read().splitlines() if l.strip()]
# local/ holds this machine's private notes and local.example/ holds their templates:
# neither belongs in the browsable documentation.
files = [f for f in files if not f.startswith('local/') and not f.startswith('local.example/')]
mapping, used, rows = {}, set(), []
for rel in files:
    name = special.get(rel)
    if name is None:
        name = os.path.basename(rel)[:-3].lower() + '.html'
        if name in used or name in reserved:
            name = rel.replace('/', '-')[:-3].lower() + '.html'
    if name in used:
        sys.stderr.write('build-html: two sources claim %s\n' % name); sys.exit(3)
    used.add(name)
    mapping[rel] = name
    rows.append((rel, name, title_of(rel)))

pathlib.Path(mapf).write_text(json.dumps(mapping, indent=1, sort_keys=True), encoding='utf-8')
with open(orderf, 'w', encoding='utf-8') as fh:
    for rel, name, title in sorted(rows, key=lambda r: r[1]):
        fh.write('%s\t%s\t%s\n' % (rel, name, title))
PYEOF

python3 "$TMPD/map.py" "$TMPD/list" "$MAPF" "$ORDER" || { echo "build-html: could not map pages" >&2; exit 3; }

# --- 2. render one page per doc ----------------------------------------------
rendered=0
while IFS="$(printf '\t')" read -r rel name title; do
  [ -n "$rel" ] || continue
  RENDER_MD_MAP="$MAPF" bin/render-md.sh "$rel" "$OUT/$name" >/dev/null 2>&1 || {
    echo "build-html: could not render $rel" >&2; exit 3; }
  rendered=$((rendered + 1))
done <"$ORDER"

# --- 3. stage-2 daily reports (reports/YYYY-MM-DD.md) → html/agent-<date>.html --
for md in reports/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].md; do
  [ -f "$md" ] || continue
  day=$(basename "$md" .md)
  RENDER_MD_MAP="$MAPF" bin/render-md.sh "$md" "$OUT/agent-$day.html" >/dev/null 2>&1 || true
done

# --- 4. the index -------------------------------------------------------------
cat >"$TMPD/index.py" <<'PYEOF'
import datetime, os, re, sys
out, orderf = sys.argv[1], sys.argv[2]
docs = []
for ln in open(orderf, encoding='utf-8').read().splitlines():
    if not ln.strip():
        continue
    rel, name, title = ln.split('\t')
    if name == 'index.html':
        continue
    docs.append((name, title, rel))
docs.sort()
reports, agents = [], []
stamp_re = re.compile(r'^status-(\d{4}-\d{2}-\d{2})-(\d{4})\.html$')
for fn in os.listdir(out):
    m = stamp_re.match(fn)
    if m:
        reports.append((m.group(1) + ' ' + m.group(2)[:2] + ':' + m.group(2)[2:], fn))
    elif re.match(r'^agent-\d{4}-\d{2}-\d{2}\.html$', fn):
        agents.append((fn[6:16], fn))
reports.sort(reverse=True)
agents.sort(reverse=True)
lines = ['# mac-health-agent — this machine, in one place', '',
         'Every page below is one self-contained HTML file: no JavaScript, no network,',
         'no external assets. Generated by `bin/build-html.sh` on %s; the source of every'
         % datetime.datetime.now().strftime('%Y-%m-%d %H:%M'),
         'page is a `.md` file in the repo or in `reports/` — edit that, never the page.', '',
         '## Machine', '']
if os.path.exists(os.path.join(out, 'latest.html')):
    lines.append('| Page | What |')
    lines.append('|---|---|')
    lines.append('| [Latest status report](latest.html) | security, backup, performance, health score |')
    # latest.html is a copy of the newest status page: list only the older archive
    for label, fn in reports[1:13]:
        lines.append('| [Report %s](%s) | archived status page |' % (label, fn))
    for label, fn in agents[:12]:
        lines.append('| [Agent report %s](%s) | stage 2 analysis |' % (label, fn))
    lines.append('')
else:
    lines += ['No status report yet — run `./run.command status`.', '']
lines += ['## Documentation', '', '| Page | Title | Source |', '|---|---|---|']
for name, title, rel in docs:
    lines.append('| [%s](%s) | %s | `%s` |' % (name[:-5], name, title, rel))
lines += ['', '## What these pages are', '',
          '- Built by `bin/build-html.sh` from the tracked `.md` files and from',
          '  `reports/`: the `.md` is the source, the `.html` here is disposable.',
          '- Regenerate at any time: `./run.command help` (or `bin/build-html.sh`).',
          '- Rotate/prune the archived reports: `./run.command prune`.',
          '- Open the `reports/` folder itself: `./run.command folder`.', '']
sys.stdout.write('\n'.join(l for l in lines if l != '') + '\n')
PYEOF

python3 "$TMPD/index.py" "$OUT" "$ORDER" >"$TMPD/index.md" || { echo "build-html: could not build the index" >&2; exit 3; }
RENDER_MD_MAP="$MAPF" RENDER_MD_NO_INDEX=1 \
  bin/render-md.sh "$TMPD/index.md" "$OUT/index.html" "mac-health-agent — index" >/dev/null 2>&1 \
  || { echo "build-html: could not render the index" >&2; exit 3; }

if [ "$PRINT_PATH" -eq 1 ]; then
  echo "$OUT/index.html"
elif [ "$QUIET" -eq 0 ]; then
  echo "build-html: $rendered page(s) + index in $OUT/ (theme=$THEME)"
fi
exit 0
