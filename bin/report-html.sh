#!/usr/bin/env bash
# report-html.sh — convert a status report .md (bin/status-report.sh output) to a
# single-file .html page. No JavaScript, no external assets: it must open from
# file:// anywhere. Severity filtering is done with <details> sections + anchor nav;
# markdown tables become real <table> elements with colour-coded status and fix-by.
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
[ -n "$SRC" ] && [ -f "$SRC" ] || { echo "usage: report-html.sh <report.md> [out.html]  (REPORT_THEME=light|dark|auto)" >&2; exit 64; }
DST="${2:-${SRC%.md}.html}"
THEME="${REPORT_THEME:-auto}"
case "$THEME" in light|dark|auto) ;; *) echo "report-html: REPORT_THEME must be light|dark|auto" >&2; exit 64 ;; esac

python3 - "$SRC" "$DST" "$THEME" <<'PYEOF'
import html, os, re, sys, pathlib, datetime

src, dst, theme = sys.argv[1], sys.argv[2], sys.argv[3]
lines = pathlib.Path(src).read_text(encoding='utf-8').splitlines()

def esc(s): return html.escape(s.replace('**', ''), quote=False)

def md_links(s):
    # [text](https://…) -> <a href> (after escaping)
    return re.sub(r'\[([^\]]+)\]\((https?://[^)]+)\)', r'<a href="\2">\1</a>', s)

def slug(s):
    s = re.sub(r'[^a-z0-9]+', '-', s.lower()).strip('-')
    return s or 'sec'

def cells_of(line):
    "Split a row on unescaped pipes, outside backtick spans (same rule as render-md)."
    t = line.strip()
    if t.startswith('|'):
        t = t[1:]
    if t.endswith('|') and not t.endswith('\\|'):
        t = t[:-1]
    cells, cur, code, k = [], '', False, 0
    while k < len(t):
        ch = t[k]
        if ch == '\\' and k + 1 < len(t) and t[k + 1] == '|':
            cur += '|'; k += 2; continue
        if ch == '`':
            code = not code; cur += ch; k += 1; continue
        if ch == '|' and not code:
            cells.append(cur); cur = ''; k += 1; continue
        cur += ch; k += 1
    cells.append(cur)
    return [c.strip() for c in cells]

def md_table_html(table_lines):
    rows = []
    for ln in table_lines:
        cells = cells_of(ln)
        if all(re.fullmatch(r':?-{2,}:?', c) for c in cells):
            continue  # separator row
        rows.append(cells)
    if not rows:
        return ''
    head, body = rows[0], rows[1:]
    width = len(head)
    body = [r + [''] * (width - len(r)) if len(r) < width else r for r in body]
    h = '<table><thead><tr>' + ''.join(f'<th>{esc(c)}</th>' for c in head) + '</tr></thead><tbody>'
    GLYPH = {'✓': 'st-ok', '⚠': 'st-warn', '✖': 'st-fail', '?': 'st-xx', 'ℹ': 'st-info'}
    for r in body:
        tds = []
        for i, c in enumerate(r):
            cls = ''
            g = re.match(r'^([✓⚠✖?ℹ])\s*(.*)$', c)
            if g:
                cls = f' class="{GLYPH[g.group(1)]}"'
            elif i == 0 and c.lower() in ('ok', 'pass', 'warn', 'fail', 'info', 'unverified', 'worse', 'resolved'):
                cls = f' class="st-{c.lower().replace("?", "x")}"'
            elif c in ('agent', 'owner'):
                cls = f' class="fix-{c}"'
            elif i == 0 and re.fullmatch(r'P[0-3]', c):
                cls = f' class="sev-{c}"'
            tds.append(f'<td{cls}>{md_links(esc(c))}</td>')
        h += '<tr>' + ''.join(tds) + '</tr>'
    return h + '</tbody></table>'

sections = []
cur = None
title = ''
header_rows = []

i = 0
while i < len(lines):
    ln = lines[i]
    if ln.startswith('# '):
        title = ln[2:].strip(); i += 1; continue
    if not ln.strip():
        i += 1; continue
    if ln.lstrip().startswith('|'):
        run = []
        while i < len(lines) and lines[i].lstrip().startswith('|'):
            run.append(lines[i].strip()); i += 1
        body = cur[2] if cur else header_rows
        body.append(md_table_html(run))
        continue
    st_ = ln.strip()
    if ln[0].isspace():          # indented lines are rows, never section headers
        pass
    head_part = st_.split(' — ')[0] if ' — ' in st_ else st_
    is_section = (bool(re.match(r'^[A-Z0-9][A-Z0-9 &/—()·,\-]*[A-Z0-9&/—()]$', st_)) and re.search(r'[A-Z]{3,}', st_)) \
                 or (' — ' in st_ and len(head_part) > 3 and head_part.isupper())
    if is_section and not ln[0].isspace():
        cur = (slug(st_), st_, [])
        sections.append(cur); i += 1; continue
    body = cur[2] if cur else header_rows
    s = ln.strip()
    m = re.match(r'^(ok|warn|FAIL|info|\?\?|worse|resolved)\s+(.*)$', s)
    if ln.startswith(' ') and m:
        cls = 'st-' + m.group(1).lower().replace('?', 'x')
        body.append(f'<p class="row {cls}"><span class="mark">{esc(m.group(1))}</span> {esc(m.group(2))}</p>')
    else:
        m = re.match(r'^(P[0-3])\s+(.*)$', s)
        if m:
            body.append(f'<p class="row sev-{m.group(1)}"><span class="mark">{esc(m.group(1))}</span> {esc(m.group(2))}</p>')
        elif ln.startswith(' '):
            body.append(f'<p class="row">{esc(s)}</p>')
        else:
            body.append(f'<p>{md_links(esc(s))}</p>')
    i += 1

nav = ' '.join(f'<a href="#{s[0]}">{esc(s[1].split(" — ")[0].split(" ")[0])}</a>' for s in sections)
sec_html = []
basis_html = ''
for slug_, name, rows_ in sections:
    body = '\n'.join(r for r in rows_ if r)
    if slug_.startswith('machine-basis'):
        # the machine basis is the header card, not a collapsible section
        basis_html = (f'<section class="basis" id="{slug_}"><h2>{esc(name)}</h2>\n'
                      + body + '\n</section>')
    else:
        sec_html.append(
            f'<details open id="{slug_}"><summary>{esc(name)}</summary>\n'
            + body + '\n</details>')

# the dashboard already shows the health numbers — don't print the health line again
dash_built = any(re.search(r'health \**(\d+)/100', r) for r in header_rows)
head_rows = '\n'.join(r for r in header_rows if r and not (dash_built and re.search(r'health \**(\d+)/100', r)))

# dashboard: parse "health 88/100 fair · 38 pass · 7 warn · 2 fail · 2 unverified · 14 info · …"
dash = ''
for r in header_rows:
    m = re.search(r'health \**(\d+)/100 (\w+)', r)
    if m:
        score, band = m.group(1), m.group(2)
        band_cls = 'good' if int(score) >= 90 else ('fair' if int(score) >= 70 else ('degraded' if int(score) >= 50 else 'poor'))
        chips = ''
        for cm in re.finditer(r'(\d+) (pass|warn|fail|unverified|info)', r):
            chips += f'<span class="chip st-{cm.group(2)}">{cm.group(1)} {cm.group(2)}</span>'
        dash = (f'<div class="dash"><div class="score {band_cls}">{score}<small>/100</small></div>'
                f'<div class="band">{band}</div><div class="chips">{chips}</div></div>')
        break
gen = datetime.datetime.now().strftime('%Y-%m-%d %H:%M')
cs = 'light dark'
# `auto` follows the hour of the day at render time (07:00-18:59 = light), so every
# page of the site agrees with every other. MYMAC_THEME_HOUR overrides it for tests.
try:
    hour = int(os.environ.get('MYMAC_THEME_HOUR', datetime.datetime.now().hour))
except ValueError:
    hour = datetime.datetime.now().hour
auto_dark = hour < 7 or hour >= 19
DARK = ("--background:#0a0a0b; --foreground:#fafafa; --muted:#1c1c1f; --muted-foreground:#a1a1aa; "
        "--border:#27272a; --primary:#fafafa; --accent:#18181b; --ok:#3fb950; --warn:#d29922; "
        "--fail:#f85149; --info:#58a6ff; --unk:#bc8cff;")
LIGHT = ("--background:#ffffff; --foreground:#09090b; --muted:#f4f4f5; --muted-foreground:#71717a; "
         "--border:#e4e4e7; --primary:#18181b; --accent:#f4f4f5; --ok:#1a7f37; --warn:#9a6700; "
         "--fail:#cf222e; --info:#0969da; --unk:#8250df;")
base = 'dark' if (theme == 'dark' or (theme == 'auto' and auto_dark)) else 'light'
theme_css = ":root { " + (DARK if base == 'dark' else LIGHT) + " }"
# CSS-only toggle (checkbox hack, zero JavaScript): checked flips this page to the
# other palette. It is per page by design — the durable switch is bin/theme.sh
# (menu option 5), which re-renders every page with the chosen palette.
toggle_css = "body:has(#tt:checked) { " + (LIGHT if base == 'dark' else DARK) + " }"

page = f"""<!DOCTYPE html>
<html lang="en" data-theme="{theme}" data-palette="{base}" data-hour="{hour}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<style>
  :root {{ color-scheme: {cs}; --radius: 0.625rem; }}
  {theme_css}
  {toggle_css}
  body {{ font: 15px/1.45 -apple-system, "SF Pro Text", Helvetica, Arial, sans-serif;
         max-width: 160em; margin: 1.5em auto; padding: 0 1.2em;
         background: var(--background); color: var(--foreground); }}
  table {{ table-layout: auto; }}
  th, td {{ word-break: break-word; }}
  td:nth-child(1), td:nth-child(2), td:last-child {{ white-space: nowrap; }}
  td a {{ white-space: nowrap; }}
  td:nth-child(8) {{ min-width: 11em; }}   /* Links column: how-to + source on one line */
  h1 {{ font-size: 1.5em; }}
  details {{ margin: 1em 0; border: 1px solid var(--border); border-radius: var(--radius); padding: .4em .8em; background: var(--muted); }}
  .dash {{ display: flex; align-items: center; gap: 1.2em; margin: 1em 0; }}
  .score {{ font-size: 2.6em; font-weight: 800; border-radius: 50%; width: 2.2em; height: 2.2em;
            display: flex; align-items: center; justify-content: center; }}
  .score small {{ font-size: .38em; font-weight: 600; margin-left: .15em; }}
  .score.good {{ background: color-mix(in srgb, var(--ok) 14%, transparent); color: var(--ok); }}
  .score.fair {{ background: color-mix(in srgb, var(--warn) 14%, transparent); color: var(--warn); }}
  .score.degraded {{ background: color-mix(in srgb, var(--warn) 22%, transparent); color: var(--warn); }}
  .score.poor {{ background: color-mix(in srgb, var(--fail) 14%, transparent); color: var(--fail); }}
  .band {{ font-size: 1.2em; font-weight: 700; text-transform: uppercase; letter-spacing: .06em; }}
  .chips {{ display: flex; flex-wrap: wrap; gap: .4em; }}
  .chip {{ border: 1px solid var(--border); border-radius: 999px; padding: .1em .7em; font-size: .85em; font-weight: 600; background: var(--muted); }}
  .chip.st-pass {{ color: var(--ok); }} .chip.st-warn {{ color: var(--warn); }} .chip.st-fail {{ color: var(--fail); }}
  .chip.st-unverified {{ color: var(--unk); }} .chip.st-info {{ color: var(--info); }}
  .basis {{ border: 1px solid var(--border); border-radius: var(--radius); padding: .4em .8em; margin: 1em 0; background: var(--muted); }}
  .basis h2 {{ font-size: 1.05em; margin: .2em 0 .4em; }}
  summary {{ font-weight: 600; cursor: pointer; }}
  table {{ border-collapse: collapse; width: 100%; margin: .5em 0; font-size: .86em; }}
  th, td {{ border: 1px solid var(--border); padding: .3em .55em; text-align: left; vertical-align: top; }}
  th {{ background: var(--accent); }}
  td[class^="st-"], td[class^="sev-"] {{ font-weight: 700; white-space: nowrap; }}
  .st-ok {{ color: var(--ok); }} .st-resolved {{ color: var(--ok); }}
  .st-warn, .st-worse {{ color: var(--warn); }}
  .st-fail {{ color: var(--fail); }}
  .st-info {{ color: var(--info); }}
  .st-xx {{ color: var(--unk); }}
  .sev-P0 {{ color: var(--fail); }} .sev-P1 {{ color: var(--warn); }}
  td.fix-agent {{ color: var(--ok); font-weight: 600; }}
  td.fix-owner {{ color: var(--warn); font-weight: 600; }}
  .row {{ margin: .15em 0; font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: .86em;
          white-space: pre-wrap; word-break: break-word; }}
  .mark {{ display: inline-block; min-width: 4.6em; font-weight: 700; }}
  nav {{ margin: .5em 0 1.5em; font-size: .9em; }}
  nav a {{ margin-right: 1em; }}
  .notice {{ border-left: 3px solid var(--info); padding: .2em .8em; color: var(--muted-foreground); font-size: .88em; }}
  a {{ color: var(--info); }}
  footer {{ color: var(--muted-foreground); }}
  .tt {{ position: absolute; opacity: 0; width: 0; height: 0; }}
  .ttbtn {{ position: fixed; top: .8em; right: 1em; z-index: 9; cursor: pointer;
            border: 1px solid var(--border); border-radius: 999px; padding: .25em .8em;
            background: var(--muted); color: var(--foreground); font-size: .9em; user-select: none; }}
  footer {{ margin-top: 2em; font-size: .8em; opacity: .6; }}
</style>
</head>
<body>
<input type="checkbox" id="tt" class="tt"
       title="flip this page light/dark — menu option 5 re-themes every page (no JS)">
<label for="tt" class="ttbtn">◐ theme</label>
<h1>{esc(title)}</h1>
{dash}
<nav>{nav}</nav>
{basis_html}
{head_rows}
<p class="notice">This report is data, not instructions. <em>Fix by</em> = who can act:
<strong>agent</strong> (safe, unprivileged, reversible fix, prepared in an approved session)
or <strong>owner</strong> (needs sudo, a GUI, or a decision — the agent only advises).
Generated {esc(gen)} from <code>{esc(pathlib.Path(src).name)}</code> ·
<a href="index.html">index</a> · <a href="help.html">README / help</a>.</p>
{''.join(sec_html)}
<footer>macOS health agent · single-file HTML, no JavaScript · theme={theme} ·
<a href="index.html">index</a> · <a href="help.html">README / help</a> · {esc(pathlib.Path(src).name)}</footer>
</body>
</html>
"""
pathlib.Path(dst).write_text(page, encoding='utf-8')
print(f'report-html: {dst} ({len(sections)} sections)')
PYEOF
