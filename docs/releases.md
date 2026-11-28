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

### One-time prerequisites (owner, blast radius)

The remote is chosen: **https://github.com/mcduarte2000/mac-health-agent** — the GitHub repo
already exists (verified 2026-11-28 via `gh api repos/mcduarte2000/mac-health-agent`, public,
owned by `mcduarte2000`). The folder is not a local git repository yet, and **nothing is
pushed until the owner says the work is done**. When that happens:

```bash
git init && git add -A && git commit -m "initial import"
git remote add origin https://github.com/mcduarte2000/mac-health-agent.git
git push -u origin <branch>          # only on the owner's explicit go-ahead
```

The agent will not push, tag or create a release without an explicit go-ahead.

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
| — | — | no releases yet; `v1.0.0 — 2026-11-28` proposed, pending owner approval; nothing pushed | — |
