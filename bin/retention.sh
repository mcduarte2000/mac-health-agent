#!/bin/bash
# retention.sh — GFS (grandfather-father-son) rotation for the generated reports.
#
# Three rates, each a FIFO window of its own (the classic GFS scheme):
#   son (daily)     newest snapshot per day, for the last N days      retention.daily    (14)
#   father (weekly) newest snapshot per ISO week, for the last N      retention.weekly   (8)
#   grandfather     newest snapshot per month, for the last N         retention.monthly  (12)
#   great-grandfather  newest snapshot per year, kept FOREVER         always, at least one
#
# A file survives if it is the newest snapshot of any retained period at any rate,
# so every year keeps its representative forever (the yearly file is never deleted),
# and everything older falls out of all windows and is removed.
#
# Two directories rotate with the same windows, so a report and its page age together:
#   reports/  the .md / .json written by every run
#   html/     the .html pages (status-<stamp>.html; docs and index are never touched)
# Never touched: latest.md / latest.html / latest.json (stable aliases), index.html,
# help.html and the doc pages. Files that do not match a report name are ignored.
#
# Usage: bin/retention.sh [--dry-run] [--quiet] [--print-keep]
#                         [--dir DIR] [--now YYYY-MM-DD[-HHMM]]
#                         [--daily N] [--weekly N] [--monthly N]
#   --dir DIR   rotate only DIR (default: reports/ and html/), for tests and one-offs
# Exit: 0 ok, 3 could not run (bad dir), 64 usage error.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64
source "$ROOT/bin/lib-config.sh" 2>/dev/null || true

DIR=""; DRY=0; QUIET=0; PRINT_KEEP=0; NOW=""
RET_DAILY=""; RET_WEEKLY=""; RET_MONTHLY=""

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)    DRY=1 ;;
    --quiet)      QUIET=1 ;;
    --print-keep) PRINT_KEEP=1 ;;
    --dir)        DIR="${2:-}"; shift ;;
    --now)        NOW="${2:-}"; shift ;;
    --daily)      RET_DAILY="${2:-}"; shift ;;
    --weekly)     RET_WEEKLY="${2:-}"; shift ;;
    --monthly)    RET_MONTHLY="${2:-}"; shift ;;
    *) echo "usage: retention.sh [--dry-run] [--quiet] [--print-keep] [--dir DIR] [--now STAMP] [--daily N] [--weekly N] [--monthly N]" >&2; exit 64 ;;
  esac
  shift
done

[ -n "$DIR" ] || DIR="reports html"

# Knobs from config.json unless a flag overrode them (env var wins inside cfg is not
# needed here: retention is pure tuning, like the score weights).
[ -n "$RET_DAILY" ]   || RET_DAILY="$(cfg '.retention.daily' 14)"
[ -n "$RET_WEEKLY" ]  || RET_WEEKLY="$(cfg '.retention.weekly' 8)"
[ -n "$RET_MONTHLY" ] || RET_MONTHLY="$(cfg '.retention.monthly' 12)"

rotate() {   # $1 = directory
RET_DAILY="$RET_DAILY" RET_WEEKLY="$RET_WEEKLY" RET_MONTHLY="$RET_MONTHLY" \
DIR="$1" DRY="$DRY" QUIET="$QUIET" PRINT_KEEP="$PRINT_KEEP" NOW="$NOW" \
python3 - <<'PYEOF'
import datetime, os, re, sys

d = os.environ['DIR']
if not os.path.isdir(d):
    sys.exit(0)                 # nothing generated there yet
dry = os.environ['DRY'] == '1'
quiet = os.environ['QUIET'] == '1'
print_keep = os.environ['PRINT_KEEP'] == '1'
limits = {'day': int(os.environ['RET_DAILY'] or 14),
          'week': int(os.environ['RET_WEEKLY'] or 8),
          'month': int(os.environ['RET_MONTHLY'] or 12),
          'year': 10 ** 9}          # every year keeps its newest, forever
now_s = os.environ['NOW'].strip()
if now_s:
    for fmt in ('%Y-%m-%d-%H%M', '%Y-%m-%d'):
        try:
            now = datetime.datetime.strptime(now_s, fmt); break
        except ValueError:
            now = None
    if now is None:
        sys.stderr.write('retention: --now wants YYYY-MM-DD or YYYY-MM-DD-HHMM\n'); sys.exit(64)
else:
    now = datetime.datetime.now()
today = now.date()

# one unit per report "snapshot": status-<stamp>.md and .html share the unit
pat = re.compile(r'^(checks|report|status)-(\d{4}-\d{2}-\d{2})-(\d{4})\.(json|md|html)$')
agent = re.compile(r'^(\d{4}-\d{2}-\d{2})\.md$')
units = {}
for fn in sorted(os.listdir(d)):
    m = pat.match(fn)
    if m:
        fam, date_s, hhmm = m.group(1), m.group(2), m.group(3)
    else:
        m2 = agent.match(fn)
        if not m2:
            continue
        fam, date_s, hhmm = 'agent', m2.group(1), '0000'
    try:
        date = datetime.datetime.strptime(date_s, '%Y-%m-%d').date()
    except ValueError:
        continue
    units.setdefault((fam, date_s, hhmm), (date, []))[1].append(fn)

def period(tier, date):
    if tier == 'day':   return date
    if tier == 'month': return (date.year, date.month)
    iso = date.isocalendar()
    return (iso[0], iso[1])

# Windows are anchored on NOW, not on whatever the data happens to contain: a sparse
# set of files must not stretch the weekly window backwards into last year.
days = {today - datetime.timedelta(days=i) for i in range(limits['day'])}
weeks = {period('week', today - datetime.timedelta(days=7 * i)) for i in range(limits['week'])}
months = set()
y, m = today.year, today.month
for _ in range(limits['month']):
    months.add((y, m))
    m, y = (12, y - 1) if m == 1 else (m - 1, y)
years_present = {units[k][0].year for k in units}

# GFS runs per family (checks / report / status / agent), the way backup sets are
# rotated independently: a status page is never dropped because a checks JSON of the
# same day happened to be newer, and the stage-2 daily report is never starved by it.
families = sorted({k[0] for k in units})
keep, seen = set(), {t: set() for t in limits}
for fam in families:
    fam_units = {k: v for k, v in units.items() if k[0] == fam}
    fam_years = {v[0].year for v in fam_units.values()}
    fam_seen = {t: set() for t in limits}
    ordered = sorted(fam_units.keys(), key=lambda k: (k[1], k[2]), reverse=True)
    for key in ordered:
        date = fam_units[key][0]
        if date > today:
            continue                  # clock skew: leave future files alone
        for tier, periods in (('day', days), ('week', weeks), ('month', months)):
            per = period(tier, date)
            if per in periods and per not in fam_seen[tier]:
                fam_seen[tier].add(per); keep.add(key)
        # yearly: every year present keeps its newest snapshot, forever
        if date.year in fam_years and date.year not in fam_seen['year']:
            fam_seen['year'].add(date.year); keep.add(key)
    for tier in limits:
        seen[tier] |= fam_seen[tier]

doomed = [k for k in units if k not in keep]
files = sorted(fn for k in doomed for fn in units[k][1])
weights = {t: len(seen[t]) for t in ('day', 'week', 'month', 'year')}

if print_keep:
    for k in sorted(keep, key=lambda k: (k[1], k[2]), reverse=True):
        print('keep  ' + ', '.join(units[k][1]))

freed = 0
for fn in files:
    p = os.path.join(d, fn)
    try:
        sz = os.path.getsize(p)
    except OSError:
        sz = 0
    if dry:
        if not quiet:
            print('would delete ' + fn)
    else:
        try:
            os.remove(p); freed += sz
        except OSError as e:
            sys.stderr.write('retention: cannot delete %s: %s\n' % (fn, e))
if not quiet:
    verb = 'would delete' if dry else 'deleted'
    print('retention[%s]: kept %d snapshots (daily %d / weekly %d / monthly %d / yearly %d), %s %d files%s'
          % (os.path.basename(d.rstrip('/')), len(keep), weights['day'], weights['week'], weights['month'], weights['year'],
             verb, len(files), '' if dry else ' (%.0f KB freed)' % (freed / 1024.0)))
    if not files and not dry:
        print('retention: nothing to prune')
PYEOF
}

for d in $DIR; do rotate "$d"; done
exit 0
