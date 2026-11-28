# Releases

Every release is documented in this file **and** published to git as an annotated tag plus a
GitHub release whose notes are the same text. The agent never releases on its own: it
proposes, the owner approves, then the agent executes.

## Versioning rule — `vMAJOR.MINOR.BUGFIX`

| Bump | When |
|---|---|
| **MAJOR** | The contract breaks: exit codes change, the JSON schema changes, a script's CLI changes, a config key is removed or renamed, a check ID is retired. |
| **MINOR** | Backward-compatible addition: a new check or check group, a menu option, a config section, a document, a new script. |
| **BUGFIX** | Fixes only: a check that measured the wrong thing, a crash, a wrong count. |

**The date is always part of the release.** Tag and title are `vX.Y.Z — YYYY-MM-DD`, and the
entry in this file carries the same date. Example: `v1.2.3 — 2026-11-28`.

## Process

1. **Proposal (agent → owner, in chat).** Version, date, and the full release text
   (`### Added` / `### Changed` / `### Fixed`). Nothing is tagged before approval.
2. **Approval (owner).** Approve as-is or edit the text; the agent re-proposes if the edit
   changes the version.
3. **Execution (agent, only after approval):**
   ```bash
   # 0. pre-flight — nothing machine-specific may be staged
   git status --porcelain
   git check-ignore local reports logs state config.json   # all five must be listed
   for f in bin/*.sh run.command; do bash -n "$f"; done
   jq -e . config.example.json >/dev/null
   ./run.command status          # one clean run before tagging

   # 1. document the release in this file, commit
   git add docs/releases.md README.md
   git commit -m "docs: release vX.Y.Z — YYYY-MM-DD"

   # 2. tag and publish — the tag message and the release notes are the same text
   git tag -a vX.Y.Z -m "vX.Y.Z — YYYY-MM-DD" -m "<release text>"
   git push origin <branch> && git push origin vX.Y.Z
   gh release create vX.Y.Z --title "vX.Y.Z — YYYY-MM-DD" --notes-file <release-notes.md>

   # 3. verify
   git tag -l 'v*' && gh release view vX.Y.Z
   ```
4. **Register.** Append the row to the table below in the same commit as the release notes.

### One-time prerequisites — status 2026-11-28

Done: the GitHub repo exists and is public (`gh api repos/mcduarte2000/mac-health-agent`),
the local repo is initialised, `origin` is
`https://github.com/mcduarte2000/mac-health-agent.git`, and the **first push went to `dev`**
(commit `d8666e1`, 21 files, verified with `git ls-remote` and the GitHub branches API).

Remaining, owner-gated: every further push, every tag, every `gh release create`. The agent
asks before each one.

## Branch strategy

- **`dev` is the working branch.** All work lands there; the first push (`d8666e1`,
  2026-11-28) created it on `origin`.
- `main` is created from `dev` when the first release is cut, so the released state is
  always a tagged commit.
- Tags and GitHub releases are created **from `dev`, after owner approval of the release
  text** — the tag message and the release notes are identical.
- Pre-flight before every push or tag (run, don't assume):
  `git status --porcelain` shows only intended files, and
  `git check-ignore local reports logs state config.json` lists all five.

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
