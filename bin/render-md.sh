#!/bin/bash
# render-md.sh — render a Markdown file as one friendly, JavaScript-free HTML page.
#
# Purpose: make the project's own docs (README.md first) readable in a browser from
# the menu, with the same design tokens as the report. Not a general Markdown engine:
# it covers what our docs use — headings, paragraphs, lists (nested), fenced code,
# tables, blockquotes, rules, and inline code/bold/italic/links/autolinks.
#
# Usage: bin/render-md.sh <input.md> <output.html> [title]
set -u
export LC_ALL=C.UTF-8

SRC="${1:-}"; DST="${2:-}"
[ -n "$SRC" ] && [ -f "$SRC" ] || { echo "usage: render-md.sh <input.md> <output.html> [title]" >&2; exit 64; }
[ -n "$DST" ] || { echo "usage: render-md.sh <input.md> <output.html> [title]" >&2; exit 64; }

python3 - "$SRC" "$DST" "${3:-}" <<'PYEOF'
import html, re, sys, pathlib, datetime

src, dst, want_title = sys.argv[1], sys.argv[2], sys.argv[3]
lines = pathlib.Path(src).read_text(encoding='utf-8').splitlines()

def esc(s):
    return html.escape(s, quote=False)

def inline(s):
    s = esc(s)
    s = re.sub(r'`([^`]+)`', r'<code>\1</code>', s)
    s = re.sub(r'\*\*([^*]+)\*\*', r'<strong>\1</strong>', s)
    s = re.sub(r'(?<!\*)\*([^*]+)\*(?!\*)', r'<em>\1</em>', s)
    s = re.sub(r'\[([^\]]+)\]\((https?://[^)]+)\)', r'<a href="\2">\1</a>', s)
    s = re.sub(r'&lt;(https?://[^&]+?)&gt;', r'<a href="\1">\1</a>', s)
    return s

def slug(s):
    return re.sub(r'[^a-z0-9]+', '-', s.lower()).strip('-') or 'sec'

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
        out.append(f'<h{lvl} id="{sid}">{inline(text)}</h{lvl}>')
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
            cells = [c.strip() for c in lines[i].strip().strip('|').split('|')]
            if not all(re.fullmatch(r':?-{2,}:?', c) for c in cells):
                rows.append(cells)
            i += 1
        if rows:
            h = '<table><thead><tr>' + ''.join(f'<th>{inline(c)}</th>' for c in rows[0]) + '</tr></thead><tbody>'
            for r in rows[1:]:
                h += '<tr>' + ''.join(f'<td>{inline(c)}</td>' for c in r) + '</tr>'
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
        out.append(f'<{tag}>' + ''.join(f'<li>{x}</li>' for x in items) + f'</{tag}>')
        continue
    para = []
    while i < n and lines[i].strip() and not re.match(r'^(#{1,6}\s|\s*```|\s*\||\s*>|\s*([-*+]|\d+\.)\s|---+\s*$)', lines[i]):
        para.append(inline(lines[i].strip())); i += 1
    out.append('<p>' + ' '.join(para) + '</p>')

if not title:
    title = pathlib.Path(src).name
navhtml = ' '.join(f'<a href="#{s}">{esc(t)}</a>' for s, t in nav[:14])
body_html = '\n'.join(out)
gen = datetime.datetime.now().strftime('%Y-%m-%d %H:%M')

page = f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{esc(title)}</title>
<style>
  :root {{ color-scheme: light dark; --background:#ffffff; --foreground:#09090b;
    --muted:#f4f4f5; --muted-foreground:#71717a; --border:#e4e4e7; --accent:#f4f4f5;
    --link:#0969da; --radius:0.625rem; }}
  @media (prefers-color-scheme: dark) {{ :root {{ --background:#0a0a0b; --foreground:#fafafa;
    --muted:#1c1c1f; --muted-foreground:#a1a1aa; --border:#27272a; --accent:#18181b;
    --link:#58a6ff; }} }}
  body {{ font: 16px/1.55 -apple-system, "SF Pro Text", Helvetica, Arial, sans-serif;
    max-width: 60em; margin: 1.5em auto; padding: 0 1.2em; background: var(--background);
    color: var(--foreground); }}
  h1, h2, h3, h4 {{ line-height: 1.25; }}
  h1 {{ font-size: 1.9em; }} h2 {{ font-size: 1.4em; margin-top: 1.6em; border-bottom: 1px solid var(--border); padding-bottom: .2em; }}
  a {{ color: var(--link); }}
  code {{ background: var(--muted); border: 1px solid var(--border); border-radius: .3em;
    padding: .05em .3em; font: .88em ui-monospace, "SF Mono", Menlo, monospace; }}
  pre {{ background: var(--muted); border: 1px solid var(--border); border-radius: var(--radius);
    padding: .8em 1em; overflow-x: auto; }}
  pre code {{ border: 0; background: none; padding: 0; font-size: .85em; }}
  table {{ border-collapse: collapse; width: 100%; margin: 1em 0; font-size: .92em; }}
  th, td {{ border: 1px solid var(--border); padding: .35em .55em; text-align: left; vertical-align: top; }}
  th {{ background: var(--accent); }}
  blockquote {{ border-left: 3px solid var(--border); margin: .8em 0; padding: .2em .9em;
    color: var(--muted-foreground); }}
  nav {{ margin: .6em 0 1.6em; font-size: .9em; }}
  nav a {{ margin-right: 1em; white-space: nowrap; }}
  footer {{ margin-top: 2.5em; font-size: .8em; color: var(--muted-foreground); }}
</style>
</head>
<body>
<nav>{navhtml}</nav>
{body_html}
<footer>Rendered {esc(gen)} from <code>{esc(pathlib.Path(src).name)}</code> by bin/render-md.sh · single file, no JavaScript.</footer>
</body>
</html>
"""
pathlib.Path(dst).write_text(page, encoding='utf-8')
print(f'render-md: {dst}')
PYEOF
