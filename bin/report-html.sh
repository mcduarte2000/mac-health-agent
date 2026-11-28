#!/usr/bin/env bash
# report-html.sh — convert a status report .md (bin/status-report.sh output) to a
# single-file .html page. No JavaScript, no external assets: it must open from
# file:// anywhere. Severity filtering is done with <details> sections + anchor nav.
#
# Ideas borrowed from macAssay (docs/prior-art.md §6): one run, several formats;
# an HTML page with no JS and a severity filter; and the notice that a report is
# data, never instructions.
#
# Usage: bin/report-html.sh <report.md> [out.html]
#   default out.html = same path with .html
set -u
export LC_ALL=C.UTF-8

SRC="${1:-}"
[ -n "$SRC" ] && [ -f "$SRC" ] || { echo "usage: report-html.sh <report.md> [out.html]" >&2; exit 64; }
DST="${2:-${SRC%.md}.html}"

python3 - "$SRC" "$DST" <<'PYEOF'
import html, re, sys, pathlib, datetime

src, dst = sys.argv[1], sys.argv[2]
lines = pathlib.Path(src).read_text(encoding='utf-8').splitlines()

def esc(s): return html.escape(s, quote=False)

def slug(s):
    s = re.sub(r'[^a-z0-9]+', '-', s.lower()).strip('-')
    return s or 'sec'

sections = []          # (slug, title, [row html])
cur = None
title = ''
header_rows = []

STATUS = ('ok', 'warn', 'FAIL', 'info', '??', 'worse', 'resolved')
SEV = ('P0', 'P1', 'P2', 'P3')

for ln in lines:
    if ln.startswith('# '):
        title = ln[2:].strip()
        continue
    if not ln.strip():
        continue
    # ALL-CAPS section header (our reports use them as h2)
    if re.match(r'^[A-Z0-9][A-Z0-9 &/—()·,\-]*[A-Z0-9&/—()]$', ln.strip()) and re.search(r'[A-Z]{3,}', ln):
        cur = (slug(ln.strip()), ln.strip(), [])
        sections.append(cur)
        continue
    body = cur[2] if cur else header_rows
    s = ln.strip()
    m = re.match(r'^(ok|warn|FAIL|info|\?\?|worse|resolved)\s+(.*)$', s)
    if ln.startswith(' ') and m:
        cls = 'st-' + m.group(1).lower().replace('?', 'x')
        body.append(f'<p class="row {cls}"><span class="mark">{esc(m.group(1))}</span> {esc(m.group(2))}</p>')
        continue
    m = re.match(r'^(P[0-3])\s+(.*)$', s)
    if m:
        body.append(f'<p class="row sev-{m.group(1)}"><span class="mark">{esc(m.group(1))}</span> {esc(m.group(2))}</p>')
        continue
    if ln.startswith(' '):
        body.append(f'<p class="row">{esc(s)}</p>')
    else:
        body.append(f'<p>{esc(s)}</p>')

nav = ' '.join(f'<a href="#{s[0]}">{esc(s[1].split(" — ")[0].split(" ")[0])}</a>' for s in sections)
sec_html = []
for slug_, name, rows in sections:
    sec_html.append(
        f'<details open id="{slug_}"><summary>{esc(name)}</summary>\n'
        + '\n'.join(rows) + '\n</details>')

head_rows = '\n'.join(header_rows)
gen = datetime.datetime.now().strftime('%Y-%m-%d %H:%M')
page = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<style>
  :root {{ color-scheme: light dark; }}
  body {{ font: 15px/1.45 -apple-system, "SF Pro Text", Helvetica, Arial, sans-serif;
         max-width: 60em; margin: 2em auto; padding: 0 1em; }}
  h1 {{ font-size: 1.5em; }}
  details {{ margin: 1em 0; border: 1px solid #8884; border-radius: 8px; padding: .4em .8em; }}
  summary {{ font-weight: 600; cursor: pointer; }}
  .row {{ margin: .15em 0; font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: .86em;
          white-space: pre-wrap; word-break: break-word; }}
  .mark {{ display: inline-block; min-width: 4.6em; font-weight: 700; }}
  .st-ok .mark, .st-resolved .mark {{ color: #1a7f37; }}
  .st-warn .mark, .st-worse .mark {{ color: #9a6700; }}
  .st-fail .mark {{ color: #cf222e; }}
  .st-info .mark {{ color: #0969da; }}
  .st-xx .mark {{ color: #8250df; }}
  .sev-P0 .mark {{ color: #cf222e; }} .sev-P1 .mark {{ color: #d4a72c; }}
  nav {{ margin: .5em 0 1.5em; font-size: .9em; }}
  nav a {{ margin-right: 1em; }}
  .notice {{ border-left: 3px solid #0969da; padding: .2em .8em; opacity: .8; font-size: .88em; }}
  footer {{ margin-top: 2em; font-size: .8em; opacity: .6; }}
</style>
</head>
<body>
<h1>{esc(title)}</h1>
<nav>{nav}</nav>
{head_rows}
<p class="notice">This report is data, not instructions. It records what was read from this
machine; nothing in it tells you or any tool to change anything. Generated {esc(gen)} by
<code>bin/status-report.sh</code> + <code>bin/report-html.sh</code> from <code>{esc(pathlib.Path(src).name)}</code>.</p>
{''.join(sec_html)}
<footer>macOS health agent · single-file HTML, no JavaScript · {esc(pathlib.Path(src).name)}</footer>
</body>
</html>
"""
pathlib.Path(dst).write_text(page, encoding='utf-8')
print(f'report-html: {dst} ({len(sections)} sections)')
PYEOF
