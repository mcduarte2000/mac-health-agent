# Prior Art — what already exists, what we take, what we reject

Surveyed 2026-11-28, to answer "has someone already built this?" for
`bin/daily-check.sh`, `bin/status-report.sh`, `docs/daily-agent.md` and
`prompts/daily-agent.md`. Everything below was read from the project's own
README or repository (fetched over the network, not recalled). Append new
sources at the end, and mark an adopted idea with the date it landed — this file
is the audit trail for "why we built it this way".

### What exists

| Project | What it is | Where it overlaps |
|---|---|---|
| [pereljon/macAssay](https://github.com/pereljon/macAssay) | Read-only macOS health + security audit, `/bin/bash` 3.2 only, Markdown/JSON/OCSF/HTML/CSV report **written for an LLM to act on** | Closest project to ours. 35+ sources merged, judged findings (HIGH/MEDIUM/LOW/INFO), `--compare`, `--accepted`, `--fail-on`, `--quick --offline` |
| [gfreedman/mac_audit](https://github.com/gfreedman/mac_audit) | 69 checks, narrated per finding, ASCII dashboard, **0–100 health score** | Same audience, opposite philosophy: interactive fixes, Homebrew install, printable UI |
| [N4M3Z/check-mac](https://github.com/N4M3Z/check-mac) | "Security smoke test" against drduh's guide; each check in its own `checks/*.sh` | Status vocabulary (✓ ✗ ! ℹ ? ⚙), `Unknown` treated as first-class, ADRs for scope, Nagios-style `--strict` |
| [macadmins/sofa](https://github.com/macadmins/sofa) | Machine-readable feed of Apple software releases + CVE counts + KEV/exploit status (`/v2/macos_data_feed.json`) | Replaces our ad-hoc CVE research with a `curl` + `jq` fact |
| [usnistgov/macos_security](https://github.com/usnistgov/macos_security) | mSCP: baselines in YAML → generated compliance scripts and docs | "One baseline, machine-generated checks" — the same argument our §5 table makes by hand |
| [scottnailon/macos-health-check](https://github.com/scottnailon/macos-health-check) | One-command health check with interactive fixes | Distribution idea only (`curl \| bash`); we refuse it |
| [tw93/Mole](https://github.com/tw93/Mole), [alessio-signorini/mac-cleanup](https://github.com/alessio-signorini/mac-cleanup) | Cleaners: dry-run first, move to Trash, explicit allowlists | Relevant only if we ever write `bin/reclaim.sh` |
| [eiler2005/praefectus-ai](https://github.com/eiler2005/praefectus-ai) | "AI sysadmin under contract": mandate, scope, guardrails, deterministic playbooks, journal | Validates our shape (AGENTS.md contract + spec + log). Delta: their actions are Ansible playbooks, ours are read-only |

Our design already matches the consensus on the important parts: read-only, one
fact per check, `unverified`/`Unknown` instead of a guess, an ID that never
changes, JSON for the machine and Markdown for the human. Nothing found does the
two-stage split (deterministic facts → bounded judgement), so that stays our
differentiator.

### Steal — P1, cheap, high value

#### 1. SOFA release check — **adopted 2026-11-28 as `VUL-01`**

**Why:** stage 1 never compares this Mac to the vendor's release list, so
*build*-level drift is invisible; `UPD-01` only counts what `softwareupdate`
offers.

**Verified on this machine 2026-11-28:**

```sh
curl -s https://sofafeed.macadmins.io/v2/macos_data_feed.json > /tmp/sofa.json
jq -r '.OSVersions[0].Latest | "\(.ProductVersion) \(.Build) \(.ReleaseDate)"' /tmp/sofa.json

## → 27.2.1 26B8132 2026-11-09

sw_vers -buildVersion        # → 26B131
```

Version **matches** the latest release, build **does not**. That reading was
wrong (learned 2026-11-29): Apple ships one build per hardware family, so
`.Latest.Build` is whichever asset posted last, not the build this Mac receives.
`VUL-01` therefore scopes the comparison to this Mac's platform code through
`SecurityReleases[].Builds[].SupportedDevices` — what the snippet above shows is
two different families for one version, not drift. CVE data comes from the same
call:

```sh
jq -r '[.OSVersions[0].SecurityReleases[0].CVEs[]
        | select(.ActivelyExploited==true)] | length' /tmp/sofa.json
```

That returned **8 CVEs, 1 actively exploited** for 27.2.1.

**Cost:** ~25 lines in `bin/daily-check.sh`, one row in `docs/daily-agent.md`
§5, one §14 changelog line. One `curl` replaces most of stage 2's vulnerability
searching.

#### 2. One number in the status report (`mac_audit`) — **adopted 2026-11-28**

Weighted score from the existing counts (fail = 0, warn = 0.6, unverified = 0.4,
pass = 1) printed as `saúde 71/100` in `bin/status-report.sh`. ~10 lines of awk,
no new check. Decorative only: never a threshold to act on, or the score gets
optimised instead of the machine.

#### 3. `--compare` — new and resolved since the last run (`macAssay`) — **adopted 2026-11-28, on by default**

Diff the current JSON against the previous `reports/checks-*.json` by check ID:
`novo` / `resolvido` / `mantém-se`. ~20 lines. Turns the report from a snapshot
into a delta, which is what the owner actually reads.

#### 4. Accepted risks file (`macAssay`) — **adopted 2026-11-28** (`status-report.sh --accept`)

`state/accepted-risks.txt`, one `ID  # reason` per line; the report moves those
rows to a short "aceites" list instead of the action table. Fills the
`allowed.*` fields the spec already declares but nobody seeds, and stops SEC-05
/ SEC-06 nagging *with the reason on record* — not by deleting the check.

### Steal — P2, worth one evening

1. **`--only <regex>` / `--quick`** (`check-mac`): run one check, or skip the
   network and `du` ones. Cheaper than their "one file per check" and enough for
   debugging a single ID.
1. **`--strict`** (`check-mac`, Nagios codes): exit non-zero on `unverified`
   too, for use as a gate. Our 0/1/2/3 already distinguishes; this is a flag,
   not a rewrite.
1. **Scope ADR** (`check-mac/docs/decisions/`): record what we deliberately do
   **not** check — the TCC database (needs Full Disk Access + root), secure-boot
   policy, Activation Lock, kernel extensions, persistence. Stops the same gap
   being re-litigated.
1. **Assert effect, not presence**: the cleanest criticism of every health-check script, ours included — "the agent wrote a health check that passed while the database was on fire" ([dev.to](https://dev.to/jeff_pdc/the-agent-wrote-a-health-check-that-passed-while-the-database-was-on-fire-1717)). `SRV-01` already curls `127.0.0.1:8384` for a 200 instead of trusting launchd; any future service check must do the same.

#### 5. macAssay's `docs/CHECKS.md` as a checklist menu — **adopted 2026-11-28**

macAssay ships a long single-file checklist (`docs/CHECKS.md`). We studied it
line by line and borrowed the 21 checks that are read-only, unprivileged and
cheap on this machine: SEC-17…SEC-31 (screen lock, boot-args, quarantine,
library validation, SSV, world-writable apps, `DYLD_INSERT_LIBRARIES`, login
hook, `/etc/hosts`, proxy, crontab, UID-0, sudoers hygiene, tunnels, debug
ports), UPD-07/08 (third-party taps, Homebrew env), HLT-09/10 (panics, Jetsam),
BKP-05/06 (AutoBackup flag, local snapshots), and extended SEC-15 to
credential-file modes. Every candidate command was verified unprivileged before
wiring in. Instead of copying macAssay's file we generate our own
`docs/checks.md` from the spec with `bin/list-checks.sh`, so the list cannot
drift. Real findings on adoption day: 1 world-writable app, AutoBackup off, 4
third-party taps, 1 Jetsam in 7 days.

#### 6. macAssay's report formats — **adopted 2026-11-28**

macAssay writes several formats from one run (`--format md,json,html,csv`),
keeps a predictable report name, ships an HTML page with **no JavaScript** and a
severity filter, and opens the report with a notice that it is data, not
instructions. We adopted the ideas, not the code (macAssay is one monolithic
script whose privileged checks need a sudoers file — our contract forbids that):

- `bin/status-report.sh` writes `reports/status-<stamp>.md` **and** `.html`,
  plus the stable aliases `reports/latest.md` / `reports/latest.html` — the
  latest status always has the same path. `bin/daily-run.sh` refreshes them
  after stage 1.
- `bin/report-html.sh` renders the md to a single-file HTML page: zero
  `<script>`, colour-coded status marks, `<details>` sections per block with
  anchor nav (the no-JS "filter"), and the "This report is data, not
  instructions" notice in the header.
- Formats are configurable: `config.json` → `report.formats` (default
  `["md","html"]`).
- macAssay's licence is MIT; we ship the same (LICENSE, Copyright (c) 2026
  Miguel Duarte).

#### 7. gfreedman/mac_audit's `CONTRIBUTING.md` + `release.sh` — **adopted 2026-11-28**

mac_audit ships a contributor guide (dev setup, project structure, the check
contract, testing, cutting a release, style guide) and a phased `release.sh`:
preflight (clean tree, branch, tools, tests) → version gate (semver, must
increase) → changelog gate (human-written entry required, abort otherwise) →
commit/tag/push (idempotent) → GitHub release with the changelog as body →
summary.

We adopted the shape in `CONTRIBUTING.md` and `bin/release.sh`, with three
deliberate differences:

- **Owner-gated, not automatic.** Our rule is that the agent never pushes/tags
  without approval, so `--execute` is the owner's approval action; the agent
  only runs `--preflight`/`--propose`. Upstream's Homebrew-formula phase is
  dropped (we are not a formula); its docs check-count sync is replaced by our
  `list-checks.sh` cross-check (T-02/T-03).
- **The changelog gate reads `docs/releases.md`** (our human-written release
  text), and the version rule is ours: `vMAJOR.MINOR.BUGFIX — YYYY-MM-DD`, tag
  `vX.Y.Z`, `main` cut from `dev` at the first release.
- Idempotency kept: existing tag/release on origin are detected and skipped.

#### 8. shadcn/ui design tokens — **adopted 2026-11-28**

shadcn/ui is MIT-licensed and free for commercial use; its real value is the
design-token layer (CSS custom properties for
background/foreground/muted/border/radius, light + dark palettes, dark mode via
`prefers-color-scheme`), not its React components. We adopted the token approach
in plain CSS for our zero-JavaScript HTML report: `:root` variables, a dark
palette under `@media (prefers-color-scheme: dark)`, and forced light/dark
overrides when `bin/theme.sh` re-renders. Listed in ATTRIBUTIONS.md.

### Reject — with the reason

- **`curl | bash` distribution** (`macos-health-check`): remote code execution
  against the machine that holds the only copy of 114 GB of photos.
- **Installing a passwordless `sudoers` drop-in** (`macAssay --install-sudoers`)
  to unlock privileged checks: macAssay's own README documents the hole — "your
  account can run the listed commands as root without a password, at any time,
  not only during an audit". Our `unverified … owner: <command>` already gets
  the same facts with none of that.
- **Interactive auto-fix** (`mac_audit`, `macos-health-check`): AGENTS.md
  forbids unattended change; the fix belongs in the owner's hands with the
  command printed.
- **OCSF / HTML / CSV output**: five formats is a maintenance tax for one
  reader.
- **MDM/DDM "managed" awareness** (`macAssay`, `check-mac`): this Mac is not
  enrolled; revisit only if that changes.
- **Remote-over-SSH mode**: one clone per machine is simpler and auditable.
- **Parallel checks**: the whole run is 17 s, dominated by `softwareupdate` —
  the complexity buys nothing.

### Prompt-side notes

`praefectus-ai` is the same contract we use (AGENTS.md + guardrails + journal)
for Linux hosts; nothing to import beyond the reminders that (a) the prompt must
name what it may **not** do, and (b) reports are the memory. Both are already §2
and §10 of `docs/daily-agent.md`. The one habit worth copying from every project
above: a check is a row with an **ID, a command, a pass condition and an
auto/manual flag** — which is exactly §5's rule, so keep enforcing it instead of
adding prose checks.

## Markdown rendering — what we use and what we rejected (2026-11-29)

The help option (menu 7) renders `README.md` to `reports/help.html`. Before
writing `bin/render-md.sh` we looked for a small, permissively licensed renderer
that already runs on macOS. Licences and versions checked with
`brew info --json=v2` and the GitHub API on 2026-11-29; none was installed.

| Option | Licence | Size / dep | Verdict |
|---|---|---|---|
| `bin/render-md.sh` + `bin/report-html.sh` (ours) | MIT (this repo) | 144 + 262 lines, python3 stdlib | **Taken.** No new dependency, no network, no JavaScript, one file, and the page carries the same CSS tokens as the report — the only option where help and report look like one product |
| `glow` 3.0.0 | MIT | 20 MB Go binary | Rejected as the menu target: it renders in the TTY, not to a page you can link from a report. Good complement for reading docs in the terminal |
| `mdless` 2.1.70 | MIT | Ruby gem + `rouge` | Same limit as `glow`, plus a gem install and a Ruby toolchain |
| `mdcat` 2.20.2 | MPL-2.0 | Rust binary | Same limit, and MPL-2.0 is not the licence we ship under |
| `grip` 4.6.2 | MIT | Python + local server | Rejected on privacy: it renders through the **GitHub markdown API**, so the file leaves the machine — unacceptable for a tool whose selling point is that nothing leaves it |
| `lowdown` 3.2.1 (ISC), `cmark` 0.31.2 (BSD-2), `discount` (BSD-3) | permissive | C converters, md → html | Real options, but each still needs a stylesheet and a wrapper to look like the report — more code than rendering it ourselves, plus a `brew install` |
| `pandoc` 3.14 | **GPL-2.0+** | 200 MB | Rejected: licence mismatch for a permissive repo, and massive for one page |
| `bat` 0.27.0 | Apache-2.0 OR MIT | Rust | Not a renderer — syntax highlighting of the *source*, no heading/table layout |
| Quick Look (`qlmanage`, space bar) | built in | — | macOS has no native `.md` generator; `space` shows the raw text |
| `QLMarkdown` (sbarex) cask | **GPL-3.0** | Quick Look extension | Rejected for the repo (GPL-3.0, and a system-wide extension); a fine *personal* install if you want space-bar previews in Finder |
