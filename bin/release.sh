#!/usr/bin/env bash
# release.sh — phased release for the macOS health agent.
# Modelled on gfreedman/mac_audit's release.sh (docs/prior-art.md §7): preflight →
# version gate → changelog gate → git → GitHub release → summary, idempotent.
#
# DIFFERENCE from upstream, by user rule: this project never releases automatically.
# The agent only ever runs --preflight / --propose. `--execute` is the user's approval
# action — running it IS the approval of the proposed version and text
# (docs/releases.md). Nothing is pushed, tagged or published without it.
#
# Usage:
#   bin/release.sh --preflight                 read-only checks (fast tests), exit 0/1
#   bin/release.sh --propose vX.Y.Z            preflight + full proposal text, no mutation
#   bin/release.sh --execute vX.Y.Z            full release (user approval action)
#   bin/release.sh --execute vX.Y.Z --dry-run  preflight + print every command, no push/tag
#
# Versioning: vMAJOR.MINOR.BUGFIX, always dated — tag vX.Y.Z, title/tag message
# "vX.Y.Z — YYYY-MM-DD" (docs/releases.md). main is cut from dev at the first release.
set -u
export LC_ALL=C.UTF-8

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 64

MODE=""; VERSION=""; DRY=0
for arg in "$@"; do
  case "$arg" in
    --preflight) MODE=preflight ;;
    --propose)   MODE=propose ;;
    --execute)   MODE=execute ;;
    --dry-run)   DRY=1 ;;
    -h|--help)   sed -n '2,20p' "$0"; exit 0 ;;
    *)           VERSION="$arg" ;;
  esac
done
[ -n "$MODE" ] || { echo "usage: bin/release.sh --preflight | --propose vX.Y.Z | --execute vX.Y.Z [--dry-run]" >&2; exit 64; }

TODAY=$(date +%Y-%m-%d)
TAG="v${VERSION#v}"
TITLE="$TAG — $TODAY"
ORIGIN_REPO=$(git remote get-url origin 2>/dev/null | sed -E 's|.*[:/]([^/]+/[^/]+)\.git$|\1|; s|.*[:/]([^/]+/[^/]+)$|\1|')

fails=0
step() { printf '  %-4s %s\n' "$1" "$2"; }
pass() { step "PASS" "$1"; }
fail() { step "FAIL" "$1 — $2"; fails=$((fails+1)); }
phase() { printf '\n== %s ==\n' "$1"; }

# ---------------------------------------------------------------- preflight
preflight() {   # $1 = quick|full (test suite mode)
  phase "Phase 1 — preflight"
  local br
  br=$(git branch --show-current)
  [ "$br" = "dev" ] && pass "on branch dev" || fail "on branch dev" "currently '$br'"

  local c
  for c in git gh jq; do
    command -v "$c" >/dev/null 2>&1 && pass "tool $c present" || fail "tool $c present" "not in PATH"
  done
  gh auth status >/dev/null 2>&1 && pass "gh authenticated" || fail "gh authenticated" "run: gh auth login"

  [ -z "$(git status --porcelain)" ] && pass "clean working tree" || fail "clean working tree" "commit or stash first"

  local f rc=0
  for f in bin/*.sh run.command; do bash -n "$f" 2>/dev/null || rc=1; done
  [ "$rc" = 0 ] && pass "bash -n on all scripts" || fail "bash -n on all scripts" "syntax error"

  local n
  n=$(git check-ignore local reports html logs state config.json .DS_Store 2>/dev/null | wc -l | tr -d ' ')
  [ "$n" = 7 ] && pass "private paths gitignored (7/7)" || fail "private paths gitignored" "only $n/7 listed"

  local hits
  hits=$(git grep -lE 'BEGIN [A-Z ]*PRIVATE KEY|op:///[A-Za-z0-9]|[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}' -- . 2>/dev/null | wc -l | tr -d ' ')
  [ "$hits" = 0 ] && pass "no secrets in tracked files" || fail "no secrets" "$hits files matched"

  jq -e . config.example.json >/dev/null 2>&1 && pass "config.example.json valid JSON" || fail "config.example.json valid" "jq parse error"

  if [ "$1" = quick ]; then
    bin/run-tests.sh --quick >/dev/null 2>&1 && pass "regression tests (--quick)" || fail "regression tests (--quick)" "see bin/run-tests.sh"
  else
    bin/run-tests.sh >/dev/null 2>&1 && pass "regression tests (full)" || fail "regression tests (full)" "see bin/run-tests.sh"
  fi

  if [ -n "$VERSION" ]; then
    case "$TAG" in
      v[0-9]*.[0-9]*.[0-9]*) pass "version format $TAG (vMAJOR.MINOR.BUGFIX)" ;;
      *) fail "version format" "'$VERSION' is not vX.Y.Z" ;;
    esac
    git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1 && fail "tag $TAG absent locally" "already exists" || pass "tag $TAG absent locally"
    [ -z "$(git ls-remote --tags origin "$TAG" 2>/dev/null)" ] && pass "tag $TAG absent on origin" || fail "tag $TAG absent on origin" "already pushed"
    # the human-written release text is required to EXECUTE; --propose drafts it instead
    if [ "$MODE" = execute ]; then
      grep -qF "## $TITLE" docs/releases.md 2>/dev/null && pass "releases.md has entry '## $TITLE'" || fail "releases.md entry" "no '## $TITLE' section — write the release text first (--propose drafts it)"
    fi
  fi
}

# ---------------------------------------------------------------- proposal text
release_body() {  # extract the '## vX.Y.Z — date' section from docs/releases.md
  awk -v t="## $TITLE" '
    $0 == t {found=1; print; next}
    found && /^## / {exit}
    found {print}
  ' docs/releases.md
}

propose() {
  phase "Phase 2 — proposal for user approval"
  local body
  body=$(release_body)
  if [ -z "$body" ]; then
    body="## $TITLE

(one-line summary)

### Added
- …

### Changed
- …

### Fixed
- …
(Paste this into docs/releases.md, edit, then approve.)"
  fi
  cat <<EOF

PROPOSED RELEASE
  version : $TAG
  title   : $TITLE
  repo    : $ORIGIN_REPO
  branch  : dev (main is cut from dev at the first release)

Release text (goes to docs/releases.md, the annotated tag message and the GitHub release):

$body

Commands that --execute will run after approval:
  git push origin dev
  git push origin dev:main        # main follows the release commit
  git tag -a $TAG -m "$TITLE" -m "<release text>"
  git push origin $TAG
  gh release create $TAG --repo $ORIGIN_REPO --title "$TITLE" --notes-file <release text>

Blast radius: one push of dev, one fast-forward of main, one new tag pushed, one
GitHub release. Undo: gh release delete $TAG --yes; git push origin
:refs/tags/$TAG; git push origin :refs/heads/main (main only if you want it gone).

Nothing has been changed. Approve by running:  bin/release.sh --execute $TAG
EOF
}

# ---------------------------------------------------------------- execute
execute() {
  preflight full
  [ "$fails" = 0 ] || { echo; echo "release: $fails preflight check(s) failed — aborting, nothing was changed." >&2; exit 1; }

  if [ "$DRY" = 1 ]; then
    propose
    echo
    echo "DRY RUN — no push, no tag, no release was created."
    exit 0
  fi

  phase "Phase 3 — document in docs/releases.md and commit"
  # the entry was gated in preflight; make sure the register row mentions the tag
  if ! grep -qF "| $TAG | $TODAY |" docs/releases.md; then
    printf '| %s | %s | (see the release notes above) | %s |\n' "$TAG" "$TODAY" "$TAG" >> docs/releases.md
  fi
  if [ -n "$(git status --porcelain docs/releases.md)" ]; then
    git add docs/releases.md
    git commit -m "docs: release $TITLE" >/dev/null && pass "committed docs/releases.md" || fail "commit" "git commit failed"
  else
    pass "docs/releases.md already committed"
  fi

  phase "Phase 4 — push dev, then main (fast-forward to the release commit)"
  echo "  → git push origin dev"
  git push origin dev || exit 1
  # main always points at the released commit: created on the first release, and
  # fast-forwarded afterwards. v1.0.1 and v1.1.0 had to be finished by hand because
  # this branch only ran when main was missing.
  echo "  → git push origin dev:main"
  git push origin dev:main || exit 1
  pass "main at the release commit"

  phase "Phase 5 — annotated tag + push"
  local notes tmp
  tmp=$(mktemp -t release-notes) || exit 1
  release_body >"$tmp"
  git tag -a "$TAG" -m "$TITLE" -m "$(cat "$tmp")" && pass "tagged $TAG ($TITLE)" || exit 1
  echo "  → git push origin $TAG"
  git push origin "$TAG" || exit 1
  rm -f "$tmp"

  phase "Phase 6 — GitHub release"
  tmp=$(mktemp -t release-notes) || exit 1
  release_body >"$tmp"
  echo "  → gh release create $TAG --repo $ORIGIN_REPO --title \"$TITLE\" --notes-file …"
  gh release create "$TAG" --repo "$ORIGIN_REPO" --title "$TITLE" --notes-file "$tmp" || exit 1
  rm -f "$tmp"
  pass "GitHub release created"

  phase "Phase 7 — verify + summary"
  git ls-remote --tags origin "$TAG" | sed 's/^/  remote tag: /'
  gh release view "$TAG" --repo "$ORIGIN_REPO" --json url -q .url | sed 's/^/  release url: /'
  echo
  echo "Release $TITLE complete."
}

case "$MODE" in
  preflight) preflight quick; [ "$fails" = 0 ] && echo "preflight: all checks passed" || { echo "preflight: $fails failed" >&2; exit 1; } ;;
  propose)   [ -n "$VERSION" ] || { echo "--propose needs a version: --propose vX.Y.Z" >&2; exit 64; }
             preflight full; [ "$fails" = 0 ] || { echo "propose: $fails preflight check(s) failed" >&2; exit 1; }
             propose ;;
  execute)   [ -n "$VERSION" ] || { echo "--execute needs a version: --execute vX.Y.Z" >&2; exit 64; }
             execute ;;
esac
