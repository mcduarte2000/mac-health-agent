# Releases

Every release is documented in this file **and** published to git as an
annotated tag plus a GitHub release whose notes are the same text. The agent
never releases on its own: it proposes, the owner approves, then the agent
executes.

## Versioning rule — `vMAJOR.MINOR.BUGFIX`

| Bump | When |
|---|---|
| **MAJOR** | The contract breaks: exit codes change, the JSON schema changes, a script's CLI changes, a config key is removed or renamed, a check ID is retired. |
| **MINOR** | Backward-compatible addition: a new check or check group, a menu option, a config section, a document, a new script. |
| **BUGFIX** | Fixes only: a check that measured the wrong thing, a crash, a wrong count. |

**The date is always part of the release.** Tag and title are `vX.Y.Z —
YYYY-MM-DD`, and the entry in this file carries the same date. Example: `v1.2.3
— 2026-11-28`.

## Process — driven by `bin/release.sh`

The process is scripted (modelled on gfreedman/mac_audit's `release.sh`, see
`docs/prior-art.md` §7) but **owner-gated**: the agent only ever runs the
read-only modes; `--execute` is the owner's approval action.

1. **Proposal.** `bin/release.sh --propose vX.Y.Z` runs the full preflight
   (branch, tools, clean tree, `bash -n`, gitignore coverage, secret scan, valid
   `config.example.json`, green regression suite, tag absent locally and on
   origin, release entry present in this file) and prints the version, date,
   release text and the exact commands. Nothing is changed. The agent runs this
   mode and shows the proposal in chat.
1. **Text.** The release text is the `## vX.Y.Z — YYYY-MM-DD` section of this
   file — human-written, never auto-generated (the script refuses to execute
   without it). `--propose` drafts the section if it is missing.
1. **Approval + execution (owner).** `bin/release.sh --execute vX.Y.Z` — running
   it IS the approval. It re-runs preflight, commits this file, pushes `dev`,
   cuts `main` from `dev` at the first release, creates the annotated tag
   `vX.Y.Z` (message `vX.Y.Z — YYYY-MM-DD` + the release text), pushes the tag,
   creates the GitHub release with the same text, and verifies. `--dry-run`
   prints every command without pushing, tagging or releasing. Idempotent: an
   existing tag/release is detected and skipped.

Manual equivalent of one execution (for the record):

```bash
git push origin dev && git push origin dev:main   # main only at the first release
git tag -a vX.Y.Z -m "vX.Y.Z — YYYY-MM-DD" -m "<release text>"
git push origin vX.Y.Z
gh release create vX.Y.Z --title "vX.Y.Z — YYYY-MM-DD" --notes-file <release-notes.md>
git ls-remote --tags origin vX.Y.Z && gh release view vX.Y.Z   # verify
```

### One-time prerequisites — status 2026-11-28

Done: the GitHub repo exists and is public (`gh api repos/mcduarte2000/mac-health-agent`), the local repo is initialised, `origin` is `https://github.com/mcduarte2000/mac-health-agent.git`, and the **first push went to `dev`** (commit `d8666e1`, 21 files, verified with `git ls-remote` and the GitHub branches API).

Remaining, owner-gated: every further push, every tag, every `gh release
create`. The agent asks before each one.

## Branch strategy

- **`dev` is the working branch.** All work lands there; the first push
  (`d8666e1`, 2026-11-28) created it on `origin`.
- `main` is created from `dev` when the first release is cut, so the released
  state is always a tagged commit.
- Tags and GitHub releases are created **from `dev`, after owner approval of the
  release text** — the tag message and the release notes are identical.
- Pre-flight before every push or tag (run, don't assume): `git status
  --porcelain` shows only intended files, and `git check-ignore local reports
  logs state config.json` lists all five.

## Release text template

```markdown

## vX.Y.Z — YYYY-MM-DD

One-line summary.

### Added

- …

### Changed

- …

### Fixed

- …
```

## Register

| Version | Date | Highlights | Tag |
|---|---|---|---|
| — | — | no releases yet; `v1.0.0 — 2026-11-28` proposed, pending owner approval. First push to `dev` done (`d8666e1`, 2026-11-28) | — |
