#!/usr/bin/env bash
# install.sh — check (and optionally complete) the requirements to run the macOS
# health agent, then verify it works.
#
# Requirements, by audience:
#   the user  : macOS (Darwin), /bin/bash 3.2 (system), jq, python3
#   developer : + git   (version stamps in the report, the whole regression suite)
#   optional  : gh (releases), vibe (stage 2 analysis), Homebrew (installs the rest)
#
# What it does by default (safe, repo-local only):
#   - checks the tools above and prints the exact command for you to run for any missing one
#   - creates local/ from local.example/ and config.json from config.example.json
#     if absent (both gitignored)
#   - chmod +x run.command bin/*.sh
#   - runs bin/run-tests.sh --quick as the final verification
#
# It NEVER installs packages by itself: `brew install` only runs with the explicit
# --install-missing flag (your approval, per the repo's tier rules), and it never
# pipes curl into bash — the Homebrew installer command is printed for you to run.
#
# Usage:
#   ./install.sh                  check + local setup + quick tests
#   ./install.sh --check          check only, change nothing
#   ./install.sh --dev            also require the developer tools (git)
#   ./install.sh --install-missing   also `brew install` the missing required tools
#                                     (requires Homebrew; you approve by passing the flag)
# Exit: 0 all requirements met · 1 required tools still missing · 64 usage error
set -u
export LC_ALL=C.UTF-8

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$ROOT" || exit 64

MODE=setup
AUDIENCE=user
for arg in "$@"; do
  case "$arg" in
    --check) MODE=check ;;
    --install-missing) MODE=install ;;
    --dev) AUDIENCE=dev ;;
    -h|--help) sed -n '2,26p' "$0"; exit 0 ;;
    *) echo "usage: install.sh [--check | --install-missing] [--dev]" >&2; exit 64 ;;
  esac
done
# The user needs jq and python3. git is a developer tool: it stamps the report with a
# version and the regression suite uses it, but the reports generate fine without it.
REQUIRED_USER="jq python3"
REQUIRED_DEV="$REQUIRED_USER git"

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  PASS  %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  FAIL  %s — %s\n' "$1" "${2:-}"; }

echo "== install: requirements =="

if [ "$(uname -s)" = "Darwin" ]; then ok "macOS (Darwin $(uname -r))"; else bad "macOS" "this is $(uname -s) — the agent is macOS-only"; fi
printf '  INFO  arch %s · shell %s\n' "$(uname -m)" "$(/bin/bash --version | head -1 | sed 's/.*version //;s/ .*//')"

missing=""
[ "$AUDIENCE" = dev ] && REQUIRED="$REQUIRED_DEV" || REQUIRED="$REQUIRED_USER"
for t in $REQUIRED; do
  if command -v "$t" >/dev/null 2>&1; then
    ok "required: $t ($(command -v "$t"))"
  else
    bad "required: $t" "not found"
    missing="$missing $t"
  fi
done
if [ "$AUDIENCE" = user ]; then
  if command -v git >/dev/null 2>&1; then
    printf '  INFO  git present — report version stamps and the regression suite work\n'
  else
    printf '  INFO  git absent — fine for running the agent; needed to develop it (--dev)\n'
  fi
fi
for t in gh vibe brew; do
  if command -v "$t" >/dev/null 2>&1; then
    printf '  INFO  optional: %s present\n' "$t"
  else
    printf '  INFO  optional: %s absent — needed only for: %s\n' "$t" \
      "$( [ "$t" = gh ] && echo 'releases (bin/release.sh)' ; [ "$t" = vibe ] && echo 'stage 2 (bin/daily-run.sh)' ; [ "$t" = brew ] && echo 'installing missing tools / UPD checks' )"
  fi
done

if [ -n "$missing" ]; then
  if [ "$MODE" = install ] && command -v brew >/dev/null 2>&1; then
    echo "== install: brew install$missing (you passed --install-missing) =="
    # shellcheck disable=SC2086
    brew install$missing || bad "brew install$missing" "failed"
  else
    echo
    echo "  Missing required tools:$missing"
    if ! command -v brew >/dev/null 2>&1; then
      echo "  Install Homebrew first (run this yourself — we never pipe curl into bash):"
      echo '    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
    fi
    echo "  Then either re-run:  ./install.sh --install-missing"
    echo "  or install by hand:  brew install$missing"
  fi
fi

if [ "$MODE" = check ]; then
  echo "== install: --check mode — not touching local/, config.json or permissions =="
else
  echo "== install: local setup =="
  if [ ! -d local ]; then
    cp -R local.example local && ok "created local/ from local.example/ (gitignored — edit local/machine.md)" \
      || bad "local/" "cp failed"
  else ok "local/ already exists"; fi
  if [ ! -f config.json ]; then
    cp config.example.json config.json && ok "created config.json from config.example.json (gitignored)" \
      || bad "config.json" "cp failed"
  else ok "config.json already exists"; fi
  chmod +x run.command bin/*.sh 2>/dev/null && ok "chmod +x run.command bin/*.sh" || bad "chmod" "failed"
fi

echo "== install: verify (regression suite, quick) =="
if [ "${MYMAC_TESTS_RUNNING:-0}" = 1 ]; then
  printf '  SKIP  bin/run-tests.sh --quick (already running — T-14 would recurse)\n'
  pass=$((pass+1))
elif bin/run-tests.sh --quick >/dev/null 2>&1; then ok "bin/run-tests.sh --quick"; else bad "bin/run-tests.sh --quick" "see output above"; fi

echo
echo "install: $pass passed, $fail failed"
# still-missing required tools decide the exit code
still=""
for t in $REQUIRED; do command -v "$t" >/dev/null 2>&1 || still="$still $t"; done
if [ -n "$still" ]; then
  echo "required tools still missing:$still — see above" >&2
  exit 1
fi
[ "$fail" = 0 ] || exit 1
exit 0
