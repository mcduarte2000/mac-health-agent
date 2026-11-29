#!/bin/bash
# render-md.sh — render a Markdown file as one friendly, JavaScript-free HTML page.
#
# Purpose: make the project's own docs readable in a browser from the menu, with the
# same design tokens as the report. Not a general Markdown engine: it covers what our
# docs use — headings, paragraphs, lists (nested), fenced code, tables, blockquotes,
# rules, and inline code/bold/italic/links/autolinks.
#
# Links: an http(s) link stays as it is; a link to another tracked .md file becomes a
# link to its rendered page, using the map bin/build-html.sh writes (so pages link to
# each other inside html/). Anything else is printed as text, never as a dead link.
#
# Usage: bin/render-md.sh <input.md> <output.html> [title]
# Env:
#   REPORT_THEME=auto|light|dark   palette; default auto (follows the OS)
#   RENDER_MD_MAP=<file.json>      {"docs/tests.md": "tests.html", ...} written by
#                                  build-html.sh; without it .md links are rewritten
#                                  to <basename>.html (README.md → help.html)
#   RENDER_MD_NO_INDEX=1           do not print the back-link to index.html
# Exit: 0 ok, 3 could not write, 64 usage error.
set -u
export LC_ALL=C.UTF-8

SRC="${1:-}"; DST="${2:-}"
[ -n "$SRC" ] && [ -f "$SRC" ] || { echo "usage: render-md.sh <input.md> <output.html> [title]" >&2; exit 64; }
[ -n "$DST" ] || { echo "usage: render-md.sh <input.md> <output.html> [title]" >&2; exit 64; }

THEME="${REPORT_THEME:-auto}"
case "$THEME" in light|dark|auto) ;; *) echo "render-md: REPORT_THEME must be light|dark|auto" >&2; exit 64 ;; esac

python3 - "$SRC" "$DST" "${3:-}" "$THEME" <<'PYEOF'
import html, json, os, re, sys, pathlib, datetime

src, dst, want_title, theme = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
lines = pathlib.Path(src).read_text(encoding='utf-8').splitlines()

linkmap = {}
mappath = os.environ.get('RENDER_MD_MAP', '')
if mappath:
    try:
        linkmap = json.loads(pathlib.Path(mappath).read_text(encoding='utf-8'))
    except (OSError, ValueError):
        linkmap = {}

def esc(s):
    return html.escape(s, quote=False)

def target_href(path):
    """Relative .md target -> the page we rendered for it, or None (do not link)."""
    clean = path.strip()
    while clean.startswith('./'):
        clean = clean[2:]
    clean = clean.lstrip('/')
    if clean in linkmap:
        return linkmap[clean]
    low = clean.lower()
    if low.endswith('.html'):
        return clean
    if low.endswith('.md'):
        if low.endswith('readme.md'):
            return 'help.html'
        return clean.rsplit('/', 1)[-1][:-3].lower() + '.html'
    return None

def link(m):
    text, target = m.group(1), m.group(2)
    if re.match(r'^(https?:|mailto:)', target):
        return '<a href="%s">%s</a>' % (target, text)
    path, _, anchor = target.partition('#')
    href = target_href(path) if path else None
    if href is None:
        return text                      # not a page we render: plain text, no dead link
    if anchor:
        href += '#' + anchor
    return '<a href="%s">%s</a>' % (href, text)

def inline(s):
    s = esc(s)
    s = re.sub(r'`([^`]+)`', r'<code>\1</code>', s)
    s = re.sub(r'\*\*([^*]+)\*\*', r'<strong>\1</strong>', s)
    s = re.sub(r'(?<!\*)\*([^*]+)\*(?!\*)', r'<em>\1</em>', s)
    s = re.sub(r'\[([^\]]+)\]\(([^)\s]+)\)', link, s)
    s = re.sub(r'&lt;(https?://[^&]+?)&gt;', r'<a href="\1">\1</a>', s)
    return s

def slug(s):
    return re.sub(r'[^a-z0-9]+', '-', s.lower()).strip('-') or 'sec'

def cells_of(line):
    """Split a table row on unescaped pipes, outside backtick spans.

    A cell may legitimately contain a pipe: `\\|` is an escaped one (how the agent
    report quotes a shell command), and a pipe inside `code` never separates cells.
    Splitting naively on '|' pushed the SEC-13 row into nine columns.
    """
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

out, nav = [], []
i, n = 0, len(lines)
title = want_title
while i < n:
    ln = lines[i]
    if not ln.strip():
        i += 1; continue
    m = re.match(r'^(#{1,6})\s+(.*)$', ln)
    if m:
        lvl, text = len(m.group(1)), m.group(2).strip()
        sid = slug(text)
        if lvl == 1:
            if not title: title = text
        elif lvl == 2:
            nav.append((sid, text))
        out.append('<h%d id="%s">%s</h%d>' % (lvl, sid, inline(text), lvl))
        i += 1; continue
    if re.match(r'^(---+|\*\*\*+)$', ln.strip()):
        out.append('<hr>'); i += 1; continue
    if ln.lstrip().startswith('```'):
        j = i + 1; body = []
        while j < n and not lines[j].lstrip().startswith('```'):
            body.append(lines[j]); j += 1
        out.append('<pre><code>' + esc('\n'.join(body)) + '</code></pre>')
        i = j + 1; continue
    if ln.lstrip().startswith('|'):
        rows = []
        while i < n and lines[i].lstrip().startswith('|'):
            cells = cells_of(lines[i])
            if not all(re.fullmatch(r':?-{2,}:?', c) for c in cells):
                rows.append(cells)
            i += 1
        if rows:
            width = len(rows[0])
            h = '<table><thead><tr>' + ''.join('<th>%s</th>' % inline(c) for c in rows[0]) + '</tr></thead><tbody>'
            for r in rows[1:]:
                if len(r) < width:
                    r = r + [''] * (width - len(r))   # keep the grid rectangular
                h += '<tr>' + ''.join('<td>%s</td>' % inline(c) for c in r) + '</tr>'
            out.append(h + '</tbody></table>')
        continue
    if ln.lstrip().startswith('>'):
        body = []
        while i < n and lines[i].lstrip().startswith('>'):
            body.append(inline(lines[i].lstrip()[1:].strip())); i += 1
        out.append('<blockquote>' + ' '.join(body) + '</blockquote>')
        continue
    if re.match(r'^\s*([-*+]|\d+\.)\s+', ln):
        ordered = bool(re.match(r'^\s*\d+\.\s+', ln))
        tag = 'ol' if ordered else 'ul'
        items = []
        while i < n and re.match(r'^\s*([-*+]|\d+\.)\s+', lines[i]):
            items.append(inline(re.sub(r'^\s*([-*+]|\d+\.)\s+', '', lines[i]))); i += 1
        out.append('<%s>%s</%s>' % (tag, ''.join('<li>%s</li>' % x for x in items), tag))
        continue
    para = []
    while i < n and lines[i].strip() and not re.match(r'^(#{1,6}\s|\s*```|\s*\||\s*>|\s*([-*+]|\d+\.)\s|---+\s*$)', lines[i]):
        para.append(inline(lines[i].strip())); i += 1
    out.append('<p>' + ' '.join(para) + '</p>')

if not title:
    title = pathlib.Path(src).name

# Palette: auto follows the OS, light/dark force one palette (no JavaScript, ever).
light = ('--background:#ffffff; --foreground:#09090b; --muted:#f4f4f5; '
         '--muted-foreground:#71717a; --border:#e4e4e7; --accent:#f4f4f5; '
         '--link:#0969da; --radius:0.625rem;')
dark = ('--background:#0a0a0b; --foreground:#fafafa; --muted:#1c1c1f; '
        '--muted-foreground:#a1a1aa; --border:#27272a; --accent:#18181b; '
        '--link:#58a6ff; --radius:0.625rem;')
# `auto` follows the hour of the day at render time (07:00-18:59 = light), so every
# page of the site agrees with every other. MYMAC_THEME_HOUR overrides it for tests.
try:
    hour = int(os.environ.get('MYMAC_THEME_HOUR', datetime.datetime.now().hour))
except ValueError:
    hour = datetime.datetime.now().hour
base = 'dark' if (theme == 'dark' or (theme == 'auto' and (hour < 7 or hour >= 19))) else 'light'
root = ':root { color-scheme: light dark; %s }' % (dark if base == 'dark' else light)
# CSS-only flip (checkbox hack, zero JavaScript): per page by design — the durable
# switch is bin/theme.sh (menu option 5), which re-renders every page.
flip = 'body:has(#tt:checked) { %s }' % (light if base == 'dark' else dark)

home = ''
if os.environ.get('RENDER_MD_NO_INDEX', '') != '1':
    home = '<a class="back" href="index.html">&larr; Index</a> '
navhtml = home + ' '.join('<a href="#%s">%s</a>' % (s, esc(t)) for s, t in nav[:14])
body_html = '\n'.join(out)
# The footer names the source: relative when it lives in the repo, bare name when the
# caller rendered from a temp file (build-html.sh builds the index that way).
try:
    rel_src = os.path.relpath(src)
    shown = src if not rel_src.startswith('..') else os.path.basename(src)
except ValueError:
    shown = src

gen = datetime.datetime.now().strftime('%Y-%m-%d %H:%M')

page = """<!DOCTYPE html>
<html lang="en" data-theme="%(theme)s" data-palette="%(base)s" data-hour="%(hour)s">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>%(title)s</title>
<style>
  %(root)s
  %(flip)s
  body { font: 16px/1.55 -apple-system, "SF Pro Text", Helvetica, Arial, sans-serif;
    max-width: 60em; margin: 1.5em auto; padding: 0 1.2em; background: var(--background);
    color: var(--foreground); }
  h1, h2, h3, h4 { line-height: 1.25; }
  h1 { font-size: 1.9em; } h2 { font-size: 1.4em; margin-top: 1.6em; border-bottom: 1px solid var(--border); padding-bottom: .2em; }
  a { color: var(--link); }
  code { background: var(--muted); border: 1px solid var(--border); border-radius: .3em;
    padding: .05em .3em; font: .88em ui-monospace, "SF Mono", Menlo, monospace; }
  pre { background: var(--muted); border: 1px solid var(--border); border-radius: var(--radius);
    padding: .8em 1em; overflow-x: auto; }
  pre code { border: 0; background: none; padding: 0; font-size: .85em; }
  table { border-collapse: collapse; width: 100%%; margin: 1em 0; font-size: .92em; }
  th, td { border: 1px solid var(--border); padding: .35em .55em; text-align: left; vertical-align: top; }
  th { background: var(--accent); }
  blockquote { border-left: 3px solid var(--border); margin: .8em 0; padding: .2em .9em;
    color: var(--muted-foreground); }
  nav { margin: .6em 0 1.6em; font-size: .9em; }
  nav a { margin-right: 1em; white-space: nowrap; }
  nav a.back { font-weight: 600; }
  footer { margin-top: 2.5em; font-size: .8em; color: var(--muted-foreground); }
  .tt { position: absolute; opacity: 0; width: 0; height: 0; }
  .ttbtn { position: fixed; top: .8em; right: 1em; z-index: 9; cursor: pointer;
    border: 1px solid var(--border); border-radius: 999px; padding: .25em .8em;
    background: var(--muted); color: var(--foreground); font-size: .9em; user-select: none; }
</style>
</head>
<body>
<input type="checkbox" id="tt" class="tt"
       title="flip this page light/dark — menu option 5 re-themes every page (no JS)">
<label for="tt" class="ttbtn">&#9686; theme</label>
<nav>%(nav)s</nav>
%(body)s
<footer>Rendered %(gen)s from %(srcname)s by bin/render-md.sh &middot; single file, no JavaScript
&middot; theme=%(theme)s &middot; <a href="index.html">index</a></footer>
</body>
</html>
""" % {'title': esc(title), 'root': root, 'nav': navhtml, 'body': body_html,
       'gen': esc(gen), 'srcname': '<code>%s</code>' % esc(shown), 'theme': theme,
       'base': base, 'hour': hour, 'flip': flip}

try:
    pathlib.Path(dst).parent.mkdir(parents=True, exist_ok=True)
    pathlib.Path(dst).write_text(page, encoding='utf-8')
except OSError as e:
    sys.stderr.write('render-md: cannot write %s: %s\n' % (dst, e)); sys.exit(3)
print('render-md: ' + dst)
PYEOF
