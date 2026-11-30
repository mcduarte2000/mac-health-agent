# Daily Health Agent — Operating Spec

**Status:** v2 — stage 1 and stage 2 exist and are tested, and scheduling is
specified and built (§12); whether the job is *installed* on a given machine is
the user's call. **User:** the machine's user. **Created:** 2026-11-28,
revised 2026-11-29.
**Read with:** `AGENTS.md`, `local/maintenance-log.md`,
`local/hardening-and-maintenance.md`.

This is the contract for the daily health system: a headless pair that decides
whether the Mac is still correctly configured and tells the user **only when
something needs doing**. It is also the place where the checklist grows: when we
learn something new, or when the world learns a new vulnerability, the change
lands here first.

Written in English, like everything else here: the checks, the report, the menu
and the notifications are all English since the 2026-11-28 decision
(`local/user-preferences-and-decisions.md`). This file ships with the public
repo, so it carries no machine-specific facts — those live in `local/`.

### 0. Architecture — two stages, one responsibility each

```text
                    ┌─────────────────────────────────────────┐
  08:00 (launchd)   │ STAGE 1  bin/daily-check.sh             │
  ──────────────────> deterministic · no LLM · no sudo       │
                    │ ~2 min · read-only                      │
                    └────────────────┬────────────────────────┘
                                     │ reports/checks-<stamp>.json
                                     │ logs/daily-check.log      (exit 0/1/2)
                                     ▼
                    ┌─────────────────────────────────────────┐
                    │ STAGE 2  vibe -p prompts/daily-agent.md │
                    │ judgement · bounded web research        │
                    │ severity · dedupe · notification        │
                    └────────────────┬────────────────────────┘
                                     ▼
              reports/YYYY-MM-DD.md · state/daily-agent.json · one notification
```

**Why the split** — the deterministic half is cheap, reproducible and works
offline, so facts never depend on a model's mood. The AI half is what models are
actually good at: reading a diff, noticing that two unrelated warnings add up to
one problem, and researching whether today's CVE touches anything installed
on the machine. Expensive judgement runs only on a small JSON, not on a shell
transcript.

**The contract between them:**

| | Stage 1 (script) | Stage 2 (agent) |
|---|---|------|---|
| Identity | Facts only | Judgement only |
| Input | the machine, via read-only commands | stage 1 JSON + state + previous reports |
| Output | `reports/checks-<stamp>.json` (schema §11), `logs/daily-check.log` | `reports/YYYY-MM-DD.md`, updated state, optional notification |
| Exit codes | `0` all pass · `1` warnings · `2` failures · `3` could not run | `0` ok · non-zero = needs a human look |
| Failure mode | reports `unverified`, never guesses | notifies once ("could not validate today") |
| Needs network | only `softwareupdate`, `curl 127.0.0.1`, one SOFA request | yes, ≤ 2 searches, degrades to `unverified` |

Stage 1 must stay useful alone: if the AI layer is disabled, the JSON and the
log are still a complete health record.

### 1. Mission and non-goals

**Mission:** once a day, produce a trustworthy answer to one question — *"does
the machine need attention today?"* — and deliver it in under a minute of the
user's time.

**Non-goals, deliberately:**

- It does **not** fix anything. It observes, decides, and reports. All changes
  stay with the user (see approval tiers in `AGENTS.md`).
- It does **not** run `sudo`. Privileged checks are reported as `unverified`
  with the exact command for the user.
- It is **not** a monitoring daemon. No polling, no background processes between
  runs.
- It does **not** replace the monthly maintenance pass — it detects, it does not
  perform.

### 2. Hard contract

| Rule | Why |
|---|------|---|
| **Read-only.** Only commands from the checklist, all of which are non-mutating. | A wrong daily agent that writes is worse than no agent. |
| **No `sudo`, no password prompts.** | It runs unattended; a prompt means a hung job. |
| **No state-changing tools enabled.** Run with `--enabled-tools` limited to the file system and search tools it needs. | Least privilege. |
| **Bounded:** ≤ 5 minutes, ≤ 15 assistant turns. `--time-limit 600 --max-turns 15`. | It runs daily; a runaway is a daily runaway. |
| **Deterministic output:** always the same report skeleton, always the same state keys. | Diffs must be readable. |
| **`unverified` is a valid result.** Never guess, never infer a green from silence. | Trust is the whole product. |
| **Every claim carries its command.** | Auditable a year later. |
| **No secrets, serials, UUIDs, or tokens in reports.** | Reports get committed. |

### 3. Files it owns

```bash
docs/daily-agent.md            # this spec + the evolving checklist (source of truth)
config.example.json            # commented configuration template; config.json is the gitignored copy
bin/lib-config.sh              # config loader: env var > config.json > built-in default
bin/effective-config.sh        # prints the resolved configuration, validates config.json
bin/daily-check.sh             # STAGE 1 — deterministic checks, no sudo, ~20 s
bin/daily-run.sh               # wrapper: stage 1, then stage 2, one log, token-bounded
bin/status-report.sh           # stage-1 JSON rendered for a human: blocks, score, delta, actions
bin/notify.sh                  # one macOS notification, five lines at most
run.command                    # launcher: double-click menu over every action of the four
prompts/daily-agent.md         # STAGE 2 — the analyst's instructions
reports/checks-<stamp>.json    # stage-1 output, one per run (schema §11)
reports/status-<stamp>.md/.html # status-report.sh output — same facts, human-facing
reports/latest.md / latest.html # stable aliases of the newest status page
reports/report-<stamp>.json / latest.json # machine-basis record for the next AI run
reports/YYYY-MM-DD.md          # stage-2 report, one per day, append-only
logs/daily-check.log           # append-only human log: one header line per run + non-green rows
state/daily-agent.json         # runtime state: signatures, baselines, notifiedAt
state/accepted-risks.txt       # accepted findings, one `ID  # reason` per line
```

`local/` is gitignored and holds everything that describes one machine:
`local/machine.md`, `local/maintenance-log.md`,
`local/user-preferences-and-decisions.md` and
`local/hardening-and-maintenance.md`. `local.example/` ships the templates.
Nothing above may move machine facts into a tracked file.

Stage 1 creates `reports/`, `logs/` and `state/` on first run. `logs/` is for
humans and `tail`; `reports/` is the audit trail; `state/` is dedupe memory that
must remain disposable — if it is lost, the agent rebuilds the baseline and says
so. Never let state become the only record: the report must stand alone.

Both binaries are read-only and safe to run by hand at any time:

```bash
bin/daily-check.sh            # full run, prints findings, exit 0/1/2/3
bin/daily-check.sh --quiet    # for launchd: no stdout, JSON + log only
bin/notify.sh "Título" "Mensagem"
bin/status-report.sh          # security/hardening + performance, one page
run.command                   # menu over all four: ./run.command status|vibe|check|full|notify|report
```

`run.command` is the Finder entry point: it needs `chmod +x`, passes the exit
code of whatever it ran straight through, and refuses to open the menu when
stdin is not a TTY (so it is safe to call from a hook or a test).

`bin/status-report.sh` is the user-facing view of stage 1: it refreshes the
checks (or reuses the newest JSON with `--no-refresh`), groups the rows into
security · backup · performance · services, adds the blocking/planned progress
of `local/hardening-and-maintenance.md`, and ends with an action list carrying
each check's severity and its verification command — labels and severities are
parsed from §5 of this file, so they never drift from the spec. `--quiet` prints
only the path of the written `reports/status-<stamp>.md`, which is what
`run.command vibe` hands to the session as its opening context.

### 4. Daily procedure

Run in this order, stop early only on a hard failure of the environment itself.

1. **Bootstrap** — read `state/daily-agent.json` and the previous report. Note
   the baseline values to compare against. Read this spec's checklist.
1. **Posture** — run `SEC-*` checks.
2. **Drift** — run `CFG-*` and `SRV-*` checks; diff against baseline (new launch
   agents, new listeners, changed versions, changed security toggles).
1. **Capacity** — `HLT-*` and `BKP-*` checks with thresholds from §6.
2. **Currency** — `UPD-*` checks.
3. **Vulnerability watch** — `VUL-*` checks (§8). Bounded: ≤ 2 searches.
4. **Decide** — score findings, apply §7, choose the notification tier.
5. **Record** — write `reports/YYYY-MM-DD.md`, update `state/daily-agent.json`,
   append to `local/maintenance-log.md` **only** if something material changed
   (a check changed state, a threshold was crossed, a vulnerability affects the
   machine).

### 5. The checklist (this is the part that evolves)

Rules for the checklist itself:

- **Commands must be copy-pasteable.** Many of the tools live outside `PATH`:
  `socketfilterfw` is `/usr/libexec/ApplicationFirewall/socketfilterfw`, with no
  bare `socketfilterfw` at all, so the short name gives "command not found".
  Write the full path in the Command and Recommendation cells.
- One row per check, stable `ID`, never reused after retirement.
- Every row also carries **Recommendation** (what to do when it fails), **Why**
  (why it matters), **Links** (`[how-to](url) · [source](url)` — verifiable
  references, checked with curl), and **Fix by** (`agent` = safe, unprivileged,
  reversible — the agent can prepare it in an approved session; `user` = needs
  sudo, a GUI or a decision; `—` when the check passes). These feed the report
  tables and `docs/checks.md`. T-12 fails if a row lacks them.
- Every row must have a **command** and a **pass condition**. No check without
  both.
- `Auto` = `yes` if machine-verifiable, `manual` if only the user can confirm,
  in which case the agent reports the known answer from state or `unverified`.
- Adding/retiring rows follows §9 and is recorded in the changelog at §14.

#### SEC — security posture

| ID | Sev if failing | Check | Command | Pass condition | Auto | Recommendation | Why | Links | Fix by |
|---|---|---|---|---|---|---|---|---|---|
| SEC-01 | P0 | FileVault on | `fdesetup status` | `FileVault is On.` | yes | Enable FileVault in System Settings → Privacy & Security. | Without FileVault, physical access means full access to the disk. | [how-to](https://support.apple.com/en-us/HT204837) · [source](https://developer.apple.com/documentation/security) | user |
| SEC-02 | P0 | SIP enabled | `csrutil status` | `enabled` | yes | Never disable; re-enable from Recovery: csrutil enable. | SIP stops even root from modifying protected system files. | [how-to](https://developer.apple.com/library/archive/documentation/Security/Conceptual/System_Integrity_Protection_Guide/Introduction/Introduction.html) · [source](https://support.apple.com/en-us/HT204899) | user |
| SEC-03 | P1 | Gatekeeper on | `spctl --status` | `assessments enabled` | yes | sudo spctl --master-enable | Gatekeeper blocks unsigned or unnotarized software from running. | [how-to](https://support.apple.com/en-us/HT202491) · [source](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/AboutCS/AboutCS.html) | user |
| SEC-04 | P1 | App firewall on | `/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate` | `enabled (State = 1)` | yes | sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate on | The application firewall filters inbound network connections. | [how-to](https://support.apple.com/en-us/HT201642) · [source](https://developer.apple.com/documentation/network) | user |
| SEC-05 | P2 | Firewall stealth mode | `/usr/libexec/ApplicationFirewall/socketfilterfw --getstealthmode` | `on` — prints "Stealth mode is on" | yes | sudo /usr/libexec/ApplicationFirewall/socketfilterfw --setstealthmode on | Stealth mode makes the Mac not answer network probes at all. | [how-to](https://support.apple.com/en-us/HT201642) · [source](https://developer.apple.com/documentation/network/) | user |
| SEC-06 | P2 | No orphaned firewall path rule (see §5.1) | `socketfilterfw --listapps` pipeline in §5.1 | none outside `state/firewall-orphan-acceptances.txt` | yes | Remove stale app rules: sudo /usr/libexec/ApplicationFirewall/socketfilterfw --remove <path>, one per orphan. | Rules for uninstalled apps are dead weight and hide real drift. | [how-to](https://support.apple.com/en-us/HT201642) · [source](https://developer.apple.com/documentation/security/) | user |
| SEC-07 | P2 | Guest account off | `defaults read /Library/Preferences/com.apple.loginwindow GuestEnabled` | `0` | yes | sudo defaults write /Library/Preferences/com.apple.loginwindow GuestEnabled -bool false | A guest account is an unauthenticated way into the machine. | [how-to](https://support.apple.com/en-us/HT204899) · [source](https://ss64.com/mac/defaults.html) | user |
| SEC-08 | P1 | No autologin | same domain, key `autoLoginUser` | key absent | yes | sudo defaults delete /Library/Preferences/com.apple.loginwindow autoLoginUser | Autologin leaves a fully unlocked session at every boot. | [how-to](https://ss64.com/mac/defaults.html) · [source](https://support.apple.com/en-us/HT204899) | user |
| SEC-09 | P1 | No unexpected remote listener | `lsof -nP -iTCP -sTCP:LISTEN` | only allowlist from state | yes | Kill or firewall the unexpected listener; add to the state allowlist if expected. | A listener on 0.0.0.0 is reachable from the whole network. | [how-to](https://www.launchd.info) · [source](https://man.openbsd.org/) | user |
| SEC-10 | P1 | RealVNC not running | `pgrep -fl vncserver` | no output, or explicitly accepted in state | yes | Quit vncserver; uninstall RealVNC if unused. | A running VNC server is a remote-control backdoor. | [how-to](https://www.realvnc.com/en/connect/docs/security.html) · [source](https://support.apple.com/en-us/HT201642) | user |
| SEC-11 | P1 | FileVault personal recovery key escrowed | `sudo fdesetup haspersonalrecoverykey`, result recorded by the user in `state/user-confirmations.txt` | dated `SEC-11` line in state; without it `unverified` | manual | User confirms escrow (sudo fdesetup haspersonalrecoverykey) and records it in state. | If the personal recovery key is lost, FileVault data is unrecoverable. | [how-to](https://support.apple.com/en-us/HT204837) · [source](https://developer.apple.com/documentation/security) | user |
| SEC-12 | P2 | Secure token enabled for user | `sudo sysadminctl -secureTokenStatus $USER`, result recorded by the user in `state/user-confirmations.txt` | dated `SEC-12` line in state; without it `unverified` | manual | User checks sudo sysadminctl -secureTokenStatus and records it in state. | Secure token is required for FileVault and OS updates to apply for this user. | [how-to](https://ss64.com/mac/sysadminctl.html) · [source](https://support.apple.com/en-us/HT204837) | user |
| SEC-13 | P1 | No distrusted root CA in system bundle | `openssl crl2pkcs7 -nocrl -certfile /etc/ssl/cert.pem \| openssl pkcs7 -print_certs -noout \| grep -Eci 'AAA Certificate Services\|emSign ECC Root CA - G3'` | `0`, or accepted in state with a date | yes | Wait for a macOS update to regenerate /etc/ssl/cert.pem; use the Homebrew bundle meanwhile. | A distrusted root CA lets anyone mint trusted-looking certificates. | [how-to](https://www.ssllabs.com/ssltest/) · [source](https://support.apple.com/en-us/HT204149) | user |
| SEC-14 | P1 | DNS resolvers filter malware and phishing | `scutil --dns` — every `nameserver[N]` IP classified from `dns-providers.yaml` (the contributor-maintained table; `bin/dns-classify.py` reads it, `docs/dns-providers.md` documents it with sources), drawn from the [AdGuard DNS providers KB](https://adguard-dns.io/kb/general/dns-providers/) and each provider's docs. **Filtering** (pass): local proxy `127.0.0.1` (e.g. the NextDNS app), Quad9, Cloudflare Security/Family, CleanBrowsing Security/Adult, AdGuard DNS/Family, OpenDNS Standard/FamilyShield, Comodo Secure, ControlD block-malware variants, 360, Ali DNS, dns0.eu default, DNS4EU Protective, Yandex Safe, NextDNS anycast `45.90.28.0/22`. **Known non-filtering** (warn): Google, plain Cloudflare, Quad9 unfiltered, AdGuard unfiltered, OpenDNS Sandbox, ControlD non-filtering, Yandex Basic | every resolver is a filtering resolver or the local proxy → `pass`; a known non-filtering resolver → `warn` (queries round-robin); private or unrecognized resolvers → `info` — **not on the known-providers list**: the report tells the user to verify the resolver filters malware/phishing, pointing at `docs/dns-providers.md` and the provider references (a router or a DoH profile hides its upstream, which the machine cannot verify); no nameserver readable → `unverified` | yes | Point DNS at a filtering resolver — Quad9, Cloudflare Security 1.1.1.2, CleanBrowsing Security, AdGuard DNS, OpenDNS, or NextDNS (app or anycast) — in Network settings or on the router. If the resolver is not on the list, verify it filters before accepting it (see `docs/dns-providers.md`). | Unfiltered DNS resolves malware and phishing domains; providers without plain port-53 addresses (BebasDNS, DeCloudUs, Mullvad, DoT-only privacy resolvers) cannot appear in `scutil --dns` and are outside this check; scutil cannot see what a router or a DoH profile forwards, so unverifiable resolvers read `info`, not `warn`. | [how-to](https://support.apple.com/en-us/HT201642) · [table](dns-providers.md) · [providers](https://adguard-dns.io/kb/general/dns-providers/) · [source](https://quad9.net) | user |
| SEC-15 | P2 | `~/.ssh` private keys **and** credential files (`~/.netrc`, `~/.git-credentials`, `~/.docker/config.json`, `~/.kube/config`, `~/.config/gh/hosts.yml`, `~/.aws/credentials`) are 0600/0400 — `stat` modes only, contents never read | `stat -f %Lp` on each (key files detected by `head -1` = `*PRIVATE KEY*`) | all 600/400 | yes | chmod 600 the listed keys and credential files. | World/group-readable keys can be stolen by any local process or user. | [how-to](https://man.openbsd.org/sshd_config#StrictModes) · [source](https://www.ssh.com/academy/ssh/public-key-authentication) | agent |
| SEC-16 | P2 | No new quarantine-flagged app in `/Applications` since baseline | `xattr -l` on `/Applications/*.app`, count + newest by `stat -f %m` | no unrecognised additions | yes — **implemented 2026-11-28 as a measurement (info)**: the count and the newest app; the baseline diff stays in stage 2/state | Review new quarantine-flagged apps; remove unrecognised ones. | Quarantine flags downloaded software for review before first run. | [how-to](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/AboutCS/AboutCS.html) · [source](https://support.apple.com/en-us/HT202491) | user |
| SEC-17 | P2 | Screen lock delay | `sysadminctl -screenLock status 2>&1` (note: prints to **stderr**) | delay ≤ 300 s, not off | yes | sudo sysadminctl -screenLock on -password -delay 300 (or lower the delay). | An unlocked screen gives anyone at the keyboard full access. | [how-to](https://ss64.com/mac/sysadminctl.html) · [source](https://support.apple.com/en-us/HT201642) | user |
| SEC-18 | P1 | No dangerous `boot-args` | `nvram boot-args` | none, or none of `csr-active-config`/`kext-dev-mode=1`/`amfi*=0`/`-v`/`dart=0` | yes | sudo nvram boot-args="" to clear dangerous boot-args. | boot-args can disable SIP/AMFI or enable debug modes at boot. | [how-to](https://ss64.com/mac/nvram.html) · [source](https://developer.apple.com/library/archive/documentation/Security/Conceptual/System_Integrity_Protection_Guide/ConfiguringSystemIntegrityProtection/ConfiguringSystemIntegrityProtection.html) | user |
| SEC-19 | P2 | Download quarantine (LSQuarantine) on | `defaults read com.apple.LaunchServices LSQuarantine` | not `0` (absent = default on) | yes | sudo defaults write com.apple.LaunchServices LSQuarantine -bool true | Quarantine is a first line of defence against downloaded malware. | [how-to](https://developer.apple.com/library/archive/documentation/Security/Conceptual/CodeSigningGuide/AboutCS/AboutCS.html) · [source](https://support.apple.com/en-us/HT202491) | user |
| SEC-20 | P2 | Library validation on | `defaults read /Library/Preferences/com.apple.security.libraryvalidation DisableLibraryValidation` | not `1` | yes | sudo defaults delete /Library/Preferences/com.apple.security.libraryvalidation DisableLibraryValidation | Library validation stops unsigned code injecting into signed apps. | [how-to](https://developer.apple.com/library/archive/documentation/Security/Conceptual/System_Integrity_Protection_Guide/Introduction/Introduction.html) · [source](https://developer.apple.com/documentation/security/) | user |
| SEC-21 | P1 | Authenticated root (SSV) on | `csrutil authenticated-root status` | `enabled` | yes | Re-enable from Recovery: csrutil authenticated-root enable. | Authenticated root makes the system volume tamper-evident. | [how-to](https://developer.apple.com/library/archive/documentation/Security/Conceptual/System_Integrity_Protection_Guide/Introduction/Introduction.html) · [source](https://support.apple.com/en-us/HT204899) | user |
| SEC-22 | P1 | No world-writable apps | `find /Applications -maxdepth 2 -name '*.app' -perm -2` | none | yes | sudo chmod -R go-w on the listed .app bundles. | World-writable apps can be rewritten by any local user or process. | [how-to](https://ss64.com/mac/chmod.html) · [source](https://man.openbsd.org/chmod.1) | user |
| SEC-23 | P1 | No `DYLD_INSERT_LIBRARIES` in launchd env | `launchctl getenv DYLD_INSERT_LIBRARIES` | empty | yes | sudo launchctl unsetenv DYLD_INSERT_LIBRARIES | DYLD_INSERT_LIBRARIES injects a library into every launched process. | [how-to](https://developer.apple.com/documentation/security/hardened_runtime) · [source](https://developer.apple.com/documentation/security/hardened_runtime) | user |
| SEC-24 | P1 | No login hook | `defaults read /Library/Preferences/com.apple.loginwindow LoginHook` | key absent | yes | sudo defaults delete /Library/Preferences/com.apple.loginwindow LoginHook | A login hook runs with root privileges at every login. | [how-to](https://ss64.com/mac/defaults.html) · [source](https://www.launchd.info) | user |
| SEC-25 | P2 | `/etc/hosts` has only default entries | `awk` non-comment, non-`127.0.0.1`/`255.255.255.255`/`::1` lines | 0 extra entries | yes | Inspect /etc/hosts and restore the default entries (sudo). | Unexpected /etc/hosts entries redirect traffic silently. | [how-to](https://man.openbsd.org/hosts.5) · [source](https://man.openbsd.org/hosts.5) | user |
| SEC-26 | P2 | No system proxy | `scutil --proxy` | no `*Enable = 1` | yes | Review or remove the proxy in Network settings. | A system proxy can read and modify all proxied traffic. | [how-to](https://ss64.com/mac/scutil.html) · [source](https://developer.apple.com/documentation/network) | user |
| SEC-27 | P2 | User crontab empty or expected | `crontab -l` | no non-comment entries unless in state | yes | crontab -e and remove entries that are not yours. | Cron runs commands as you, with no prompt and no review. | [how-to](https://man.openbsd.org/crontab.5) · [source](https://www.launchd.info) | agent |
| SEC-28 | P0 | No UID-0 account besides root | `dscl . -list /Users UniqueID \| awk '$2==0 && $1!="root"'` | no output | yes | Disable or remove the extra UID-0 account immediately (sudo dscl). | A second UID-0 account is a hidden administrator backdoor. | [how-to](https://ss64.com/mac/dscl.html) · [source](https://developer.apple.com/documentation/security) | user |
| SEC-29 | P2 | sudoers hygiene — names/modes only, contents never read | `ls /etc/sudoers.d` + `stat -f '%Lp %u' /etc/sudoers` | no extra files; `440 0` | yes | Inspect /etc/sudoers.d names and modes; fix mode to 440 root:wheel (sudo). | sudoers entries grant root; a wrong mode breaks or widens sudo. | [how-to](https://www.sudo.ws/docs/man/1.9.15/sudoers.man/) · [source](https://www.sudo.ws/docs/man/sudoers.man/) | user |
| SEC-30 | P2 | No tunnel tools running | `ps -axo comm= \| grep -E 'cloudflared\|ngrok\|frpc'` | no output | yes | Stop the tunnel tool unless it is expected. | Tunnel tools expose local ports to the public internet. | [how-to](https://developers.cloudflare.com/cloudflare-one/connections/connect-networks/) · [source](https://ngrok.com/docs) | user |
| SEC-31 | P2 | No remote debugging ports | `ps -axwwo command= \| grep -E -- '--remote-debugging-port\|--inspect=' \| grep -v grep` | no output | yes | Kill the process exposing the debugging port. | A remote debugging port lets anyone control that process. | [how-to](https://man.openbsd.org/ps.1) · [source](https://developer.chrome.com/docs/devtools/remote-debugging/) | user |

##### 5.1 Note — how SEC-06 must be implemented (learned the hard way)

The naive version (`test -e` on every path from `--listapps`) is **wrong** and
was written first: it reported 37 false orphans, including `/usr/bin/dig` and
`/Applications/Roon.app`. Four traps:

1. `--listapps` pads each path with a **trailing space** → `test -e` always
   fails.
1. Paths are **percent-encoded** (`%20` for spaces, e.g. `App%20Store.app`).
2. Entries under `/private/var/folders/…` (App Translocation) and
   `/Library/SystemExtensions/…` (system extensions get a **new UUID directory
   on every update**) are ephemeral by design.
3. **Identifier-keyed rules cannot be removed at all.** The firewall store
   mixes path-keyed entries with identifier-keyed ones (shown as bundle IDs, or
   as paths resolved from stored app metadata). The editing code — GUI minus
   button and `--remove` alike — only works on path-based entries; for an
   identifier-keyed entry `--remove` is a **silent no-op** and a GUI delete
   **reverts on reopen**, even after killing the daemon (verified 2026-11-29 on
   an OneDrive File Provider `.appex` rule, in all four path forms). macOS
   auto-creates such rules for extensions (`.appex`), so an uninstalled app can
   leave one behind that nothing but a full firewall reset can clear — and that
   resets every rule. The exit is `state/firewall-orphan-acceptances.txt`:
   one decoded path per line, exact match; the check skips those paths but
   still warns on any new orphan. Acceptance is per path, never per check —
   `status-report.sh --accept SEC-06` would silence future orphans too.

Working command, verified 2026-11-28:

```bash
/usr/libexec/ApplicationFirewall/socketfilterfw --listapps 2>/dev/null \
  | grep -E "^[0-9]+ : " | sed 's/^[0-9]* : //; s/[[:space:]]*$//' \
  | while IFS= read -r p; do
      case "$p" in /*|"") continue ;; esac
      dec=$(printf '%s' "$p" | sed 's/%20/ /g')
      case "$dec" in /private/var/folders/*|/Library/SystemExtensions/*) continue ;; esac
      grep -qxF -- "$dec" state/firewall-orphan-acceptances.txt && continue
      [ -e "$dec" ] || echo "$dec"
    done
```

**Result on 2026-11-28: 20 orphaned rules across 12 apps** — Roon (×3), OneDrive
(×3), Zen (×2), Skype (×2), Teams classic (×2), Word, PowerPoint, Outlook,
Excel, Defender, Strongbox, MacFamilyTree 10, plus the stale
`Cellar/syncthing/2.0.14` path. Those are uninstalled apps whose firewall
entries were never cleaned.

Also note: `--listapps` lists a **second kind of entry that is not a path at
all** — bundle IDs such as `com.spotify.client`, `org.videolan.vlc`,
`com.ACDSystems.ACDSeePhotoStudio10` (12 of them today). Resolving those needs
`mdfind`/`lsregister`, which is slow and Spotlight-dependent. **v1 does not
check them**; it reports the count so drift is visible.

**Implementation requirement:** seed `state.dailyAgent.allowed.firewall` with
the orphans that are expected (there should be none) and with the ephemeral
prefixes above. Without a seeded allowlist, day one produces 20 findings and the
user stops reading.

#### UPD — software currency

| ID | Sev if failing | Check | Command | Pass condition | Auto | Recommendation | Why | Links | Fix by |
|---|---|---|---|---|---|---|---|---|---|
| UPD-01 | P1 | macOS security updates installed | `softwareupdate --list` | no `Recommended: YES` security items older than 14 days | yes | Install pending security updates (user: softwareupdate, needs sudo + restart). | Security updates fix known — often actively exploited — vulnerabilities. | [how-to](https://support.apple.com/en-us/HT201222) · [source](https://support.apple.com/en-us/HT201222) | user |
| UPD-02 | P2 | Any update at all pending > 30 days | same | none older than 30 days | yes | Install or schedule pending updates. | Long-pending updates accumulate into a large attack surface. | [how-to](https://support.apple.com/en-us/HT201222) · [source](https://support.apple.com/en-us/HT201541) | user |
| UPD-03 | P2 | Homebrew formulae drift | `brew outdated --quiet \| wc -l` | ≤ 10 (excludes pinned `openssl@3`) | yes | brew upgrade the listed formulae (user approves first). | Outdated formulae miss their security fixes. | [how-to](https://docs.brew.sh/Manpage#upgrade-options) · [source](https://docs.brew.sh/) | user |
| UPD-04 | P2 | Homebrew casks drift | `brew outdated --cask --quiet` | none | yes | brew upgrade --cask the listed casks. | Outdated casks miss their security fixes. | [how-to](https://docs.brew.sh/Manpage#upgrade-options) · [source](https://docs.brew.sh/) | user |
| UPD-05 | P2 | `brew doctor` clean except allowlist | `brew doctor` | only allowlisted warnings (state) | yes | Read brew doctor output and fix the listed warnings. | brew doctor warnings often hide broken installs that will fail later. | [how-to](https://docs.brew.sh/Troubleshooting) · [source](https://docs.brew.sh/) | user |
| UPD-06 | INFO | XProtect versions (payloads + config) | `defaults read .../XProtect.app/Contents/Info.plist CFBundleShortVersionString` + `defaults read .../XProtect.bundle/Contents/Resources/XProtect.meta.plist Version` | increasing over time, never decreasing | yes | — (informational: version must only increase) | XProtect versions track Apple's built-in malware signatures. | [how-to](https://support.apple.com/en-us/HT201222) · [source](https://support.apple.com/en-us/HT201222) | user |
| UPD-07 | INFO | Third-party Homebrew taps present | `ls "$(brew --prefix)/Library/Taps"` | count reported; each tap is a supply-chain trust decision | yes | Review each third-party tap; brew untap the ones you do not trust. | Third-party taps are code you run as yourself, outside Homebrew's core audit. | [how-to](https://docs.brew.sh/How-to-Create-and-Maintain-a-Tap) · [source](https://docs.brew.sh/) | user |
| UPD-08 | P2 | Homebrew attestation/re redirect checks not disabled in env | `env \| grep -cE '^HOMEBREW_(NO_VERIFY_ATTESTATIONS\|NO_INSECURE_REDIRECT)=1'` | `0` | yes | unset HOMEBREW_NO_VERIFY_ATTESTATIONS / HOMEBREW_NO_INSECURE_REDIRECT. | Disabling attestations removes Homebrew's tamper check on downloads. | [how-to](https://docs.brew.sh/Manpage#brew) · [source](https://docs.brew.sh/FAQ) | agent |

#### VUL — vulnerability watch (see §8)

| ID | Sev if failing | Check | Method | Pass condition | Auto | Recommendation | Why | Links | Fix by |
|---|---|---|---|---|---|---|---|---|---|
| VUL-01 | P0/P1 | New macOS security release affecting the installed major | `curl -s https://sofafeed.macadmins.io/v2/macos_data_feed.json` (SOFA) | the installed build is the one SOFA scopes to the machine's platform code (`ioreg -rd2 -c IOPlatformExpertDevice`); a build that belongs to another Mac family is never drift | yes | Install the newest macOS release (user: softwareupdate — agent never installs). | An older build for the machine's family leaves known CVEs — including exploited ones — open. | [how-to](https://sofafeed.macadmins.io) · [source](https://support.apple.com/en-us/HT201222) | user |
| VUL-02 | P0/P1 | CISA KEV addition for software installed on the machine | KEV catalogue + local inventory | no match | yes | Update the matched software from the KEV entry (stage 2 researches, user applies). | KEV-listed vulnerabilities are being exploited in the wild right now. | [how-to](https://www.cisa.gov/known-exploited-vulnerabilities-catalog) · [source](https://www.cisa.gov/known-exploited-vulnerabilities-catalog) | user |
| VUL-03 | P1 | Known-exploited advisory for an installed Homebrew formula | Homebrew/GitHub advisories | none | yes | Upgrade the matched Homebrew formula. | A known-exploited advisory in an installed formula is an open door. | [how-to](https://docs.brew.sh/FAQ) · [source](https://github.com/Homebrew/brew/security/advisories) | user |
| VUL-04 | P1 | Browser or VPN client below a security-release version | vendor release notes | current | yes | Update the browser/VPN client to the security release. | An outdated browser/VPN client exposes all its traffic. | [how-to](https://nvd.nist.gov) · [source](https://nvd.nist.gov/vuln/search) | user |
| VUL-05 | INFO | Advisory that does **not** apply to the machine | — | recorded as not-applicable, never notified | yes | — (recorded as not-applicable) | Recorded so the watch can show what was checked and not applicable. | [how-to](https://nvd.nist.gov) · [source](https://www.cisa.gov/known-exploited-vulnerabilities-catalog) | user |

#### HLT — hardware and capacity

| ID | Sev if failing | Check | Command | Pass condition | Auto | Recommendation | Why | Links | Fix by |
|---|---|---|---|---|---|---|---|---|---|
| HLT-01 | P0 <5%, P1 <15% | Disk free | `df -h /System/Volumes/Data` | ≥ 15% free | yes | Free space: Trash, Downloads, brew cleanup, local snapshots — see the runbook. | Low free space breaks APFS, swap and Time Machine snapshots. | [how-to](https://support.apple.com/en-us/HT201250) · [source](https://ss64.com/mac/diskutil.html) | user |
| HLT-02 | P1 | Swap pressure | `sysctl vm.swapusage` | used < 80% of total | yes | Quit the heaviest apps (ps -Ao %cpu,%mem,rss,comm -m); restart if swap stays >80%. | Swap saturation means the machine is thrashing, not merely busy. | [how-to](https://developer.apple.com/documentation/os) · [source](https://developer.apple.com/documentation/os) | user |
| HLT-03 | P2 | Uptime | `uptime` | < 30 days | yes | Restart to clear uptime and swap. | Long uptimes hide pending updates and slowly leak memory. | [how-to](https://ss64.com/mac/uptime.html) · [source](https://developer.apple.com/documentation/kernel/) | user |
| HLT-04 | P0 | SSD health | `diskutil info disk0 \| grep SMART` | `Verified` | yes | SMART failure: back up now and replace the disk. | A failing SMART status predicts imminent disk loss. | [how-to](https://ss64.com/mac/diskutil.html) · [source](https://support.apple.com/en-us/HT201250) | user |
| HLT-05 | P1 | Battery condition | `system_profiler SPPowerDataType` | `Condition: Normal`, capacity ≥ 80% | yes | Battery service if condition degrades below Normal. | A degraded battery risks swelling and sudden shutdowns. | [how-to](https://support.apple.com/en-us/HT204208) · [source](https://support.apple.com/en-us/HT203427) | user |
| HLT-06 | P1 | Thermal throttling | `pmset -g therm` | no `CPU_Speed_Limit < 100` | yes | Clear vents, reduce load; check thermals again. | Thermal throttling means the CPU is slowing down under load. | [how-to](https://ss64.com/mac/pmset.html) · [source](https://developer.apple.com/documentation/iokit/) | user |
| HLT-07 | P2 | New crash reports | find `~/Library/Logs/DiagnosticReports` -name '*.ips' -mtime -2 -not -path '*Retired*' | none newer than last run | yes | Read the newest crash reports and the crashing app's updates. | Crash reports point at a broken app or an underlying system fault. | [how-to](https://support.apple.com/en-us/HT200553) · [source](https://developer.apple.com/documentation/os/logging) | agent |
| HLT-08 | P2 | Load average sustained | `sysctl -n vm.loadavg` (single sample — two samples 60 s apart would double stage 1's runtime) | 1-min load < 2× cores | yes | Identify the load: ps -Ao %cpu,comm -r \| head. | Sustained load above 2× cores means some process is runaway. | [how-to](https://ss64.com/mac/sysctl.html) · [source](https://developer.apple.com/documentation/kernel/) | agent |
| HLT-09 | P0 | No kernel panics in 30 days | `find /Library/Logs/DiagnosticReports -name '*.panic' -mtime -30` | none | yes | Investigate panics (kexts/hardware); Apple service if recurrent. | Kernel panics indicate hardware or third-party driver faults. | [how-to](https://support.apple.com/en-us/HT200553) · [source](https://developer.apple.com/documentation/xcode) | user |
| HLT-10 | P2 | OOM/Jetsam reports in 7 days | `find /Library/Logs/DiagnosticReports -name 'JetsamEvent-*' -mtime -7 \| wc -l` | < 3 | yes | Reduce memory pressure; see HLT-02. | Jetsam events are the kernel killing processes to free memory. | [how-to](https://developer.apple.com/documentation/os/os_log) · [source](https://developer.apple.com/library/archive/technotes/tn2151/) | user |

#### BKP — backup

| ID | Sev if failing | Check | Command | Pass condition | Auto | Recommendation | Why | Links | Fix by |
|---|---|---|---|---|---|---|---|---|---|
| BKP-01 | P0 | Off-machine Time Machine destination exists | `tmutil destinationinfo` | a non-local destination | yes | Set an external/NAS destination: sudo tmutil setdestination <mount>. | Local-only backups die with the machine — theft, fire, disk failure. | [how-to](https://support.apple.com/en-us/HT201250) · [source](https://support.apple.com/en-us/HT204937) | user |
| BKP-02 | P0 >7d, P1 >48h | Last successful backup age, or a backup visibly running | `tmutil status` + `tmutil latestbackup` | ≤ 48 h — or a backup in progress | yes | Run `tmutil startbackup` once a destination exists; if `latestbackup` refuses for lack of Full Disk Access, grant it to your terminal. A running first backup is progress, never "none". | A stale backup is no backup at the moment you need it — and a row that says "none" while a backup is copying is worse than an honest unknown. | [how-to](https://ss64.com/mac/tmutil.html) · [source](https://support.apple.com/en-us/HT201250) | user |
| BKP-03 | P2 | Restore test age | state only | ≤ 90 days since last verified restore | manual | User records the date of the last verified restore test in state. | An untested restore may turn out not to work. | [how-to](https://support.apple.com/en-us/HT201250) · [source](https://support.apple.com/en-us/HT203774) | user |
| BKP-04 | P1 | `~/Pictures` included in backup | `tmutil isexcluded ~/Pictures` | not excluded | yes | sudo tmutil removeexclusion ~/Pictures | Excluded Pictures means the photo originals are unprotected. | [how-to](https://ss64.com/mac/tmutil.html) · [source](https://support.apple.com/en-us/HT201250) | user |
| BKP-05 | P2 | Time Machine AutoBackup flag on | `defaults read /Library/Preferences/com.apple.TimeMachine AutoBackup` | `1` (absent = no destination) | yes | sudo tmutil enablebackup | AutoBackup off means backups only run when started by hand. | [how-to](https://ss64.com/mac/tmutil.html) · [source](https://support.apple.com/en-us/HT201250) | user |
| BKP-06 | INFO | Local APFS snapshots count | `tmutil listlocalsnapshots / \| grep -c com.apple.TimeMachine` | reported; reclaimable via `tmutil deletelocalsnapshots` | yes | Review, then tmutil deletelocalsnapshots to reclaim space. | Local snapshots consume space but are safe to reclaim after review. | [how-to](https://ss64.com/mac/tmutil.html) · [source](https://support.apple.com/en-us/HT201250) | user |

#### SRV — services and expected state

| ID | Sev if failing | Check | Command | Pass condition | Auto | Recommendation | Why | Links | Fix by |
|---|---|---|---|---|---|---|---|---|---|
| SRV-01 | P1 | Syncthing healthy if expected started | `curl -s -o /dev/null -w "%{http_code}" http://127.0.0.1:8384/` | `200` | yes | brew services restart syncthing | Syncthing is expected to run; down means syncing has stopped. | [how-to](https://docs.syncthing.net/) · [source](https://www.launchd.info) | user |
| SRV-02 | P2 | Started services match the expected set | `brew services list` | no unexpected `started` | yes | brew services stop the unexpected services. | Unexpected running services widen the attack surface. | [how-to](https://docs.brew.sh/Manpage#services) · [source](https://www.launchd.info) | user |
| SRV-03 | P3 | Launch agent census across all three surfaces | count of `~/Library/LaunchAgents` + `/Library/LaunchAgents` + `/Library/LaunchDaemons` | count is reported (a census, not a gate — CFG-04 owns the diff) | yes | Nothing to fix here; when CFG-04 warns, `launchctl bootout` the agent you do not recognise. | Unknown launch agents run at every login — classic persistence spot, so the count is always visible even when nothing changed. | [how-to](https://www.launchd.info) · [source](https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/Introduction.html) | user |
| SRV-04 | P2 | Login item count and names unchanged | `osascript -e 'tell application "System Events" to get the name of every login item'` | matches baseline | yes | Remove unexpected login items in System Settings. | Login items run at every login, with no review. | [how-to](https://support.apple.com/en-us/HT202803) · [source](https://developer.apple.com/documentation/servicemanagement) | user |
| SRV-05 | INFO | Docker daemon state as expected | `docker ps -q` | matches baseline intent | yes | docker start/stop to match the intended state. | Docker should be in the state you intended, not drifted. | [how-to](https://docs.docker.com/engine/reference/commandline/ps/) · [source](https://docs.docker.com/) | user |

#### CFG — configuration drift

| ID | Sev if failing | Check | Command | Pass condition | Auto | Recommendation | Why | Links | Fix by |
|---|---|---|---|---|---|---|---|---|---|
| CFG-01 | P2 | `python3` resolution unchanged | `readlink -f $(command -v python3)` | matches recorded baseline | yes | Restore the recorded python3 baseline or update the baseline in state. | A changed python3 resolution usually means a brew upgrade stole the bare name. | [how-to](https://docs.brew.sh/FAQ) · [source](https://docs.brew.sh/) | user |
| CFG-02 | P2 | `node`, `git`, `brew` versions as recorded | `--version` each | baseline or newer | yes | Update the recorded tool versions in state. | Version drift from the recorded baseline is worth a conscious decision. | [how-to](https://docs.brew.sh/FAQ) · [source](https://docs.brew.sh/) | user |
| CFG-03 | P1 | `openssl@3` decision still unresolved | `brew outdated --quiet \| grep -x openssl@3` | consistent with state (`pinned`/`accepted`/`open`) | yes | Decide the openssl@3 pin question and record it in state. | The openssl@3 pin question must stay a recorded decision, not an accident. | [how-to](https://docs.brew.sh/FAQ) · [source](https://docs.brew.sh/FAQ) | user |
| CFG-04 | P3 | Additions to the allowlists (listeners, agents, doctors) | `bin/allowlist.sh diff` vs `state/allowlists.json` | no new entries — and no baseline is `unverified`, never a pass | yes | Run `bin/allowlist.sh show` to see what appeared, then `bin/allowlist.sh bless` to accept the current sets or remove the app. A baseline is created the same way. | Allowlist growth should be reviewed, not accumulated silently — and a row that advertises a comparison must perform one. | [how-to](https://docs.brew.sh/Manpage#brew) · [source](https://docs.brew.sh/) | user |

### 6. Thresholds

Centralised so a change is one edit, not a hunt.

| Threshold | Warn | Critical |
|---|---|------|---|
| Disk free | < 15% | < 5% |
| Swap used | > 80% | > 95% |
| Backup age | > 48 h | > 7 days |
| Restore test age | > 90 days | > 180 days |
| Outdated formulae | > 10 | > 30 |
| Uptime | > 30 days | > 90 days |
| Load (1 min) | > 2× cores | > 4× cores |
| Battery capacity | < 80% | < 70% |

Any threshold change here must also be reflected in `local/maintenance-log.md`
so the number has a history.

### 7. Severity, notification and dedupe

**Severity to delivery:**

| Severity | Meaning | Delivery |
|---|---|------|---|
| **P0** | Security or data-loss exposure right now | Notify immediately, any hour, one message per issue |
| **P1** | Should be fixed this week | One daily digest, 08:00–09:00 |
| **P2** | Housekeeping | Weekly digest (Mondays), or folded into the daily one if short |
| **P3/INFO** | Recorded in the report, never notified | Report only |

**Rules:**

1. **Silence means healthy.** A fully green day sends nothing — no "all good"
   pings. The report file still exists.
1. **Dedupe by signature**, not by message text:
   `{check_id}:{status}:{key_fact}`. Notify when the signature changes, when it
   worsens, or when it recovers (one recovery message, then silence).
1. **Persistent issue escalation:** a P1 unchanged for 7 consecutive runs
   escalates to P0 once, then stays quiet until it changes.
1. **One message per day maximum** for P1/P2 — a digest, not a stream. P0 may
   exceed it.
1. **Quiet hours 23:00–07:00** for everything except P0.
2. **Every notification states:** what is wrong, why it matters, the exact
   command, and the one file/section with detail. Never more than 5 lines.
1. If the run itself fails (command missing, timeout, offline), send a single
   `P1: the agent could not validate X` message — a silent broken agent is worse
   than a noisy one.

**Notification channel (v1):** macOS notification via `osascript -e 'display
notification "…" with title "Mac health agent" sound name "Ping"'` plus the
report path. Channel is an open decision (§13).

### 8. Vulnerability watch

Sources, in priority order, with limits:

1. **Apple Security Releases** (`support.apple.com/en-us/100100`) — anything
   affecting the installed macOS major, Safari, or Xcode CLT.
1. **CISA KEV catalogue** — only entries for software present in the local
   inventory.
1. **Homebrew / GitHub Security Advisories** for installed formulae and casks.
2. **Vendor release notes** for browsers, VPN, Proton Mail, Parallels.

Rules that keep this useful instead of noisy:

- **Relevance gate:** a finding is notified only if the affected software is
  installed **and** the installed version is below the fixed version. Otherwise
  it becomes a `VUL-05` not-applicable record.
- **Cite the source URL and the date checked.** An unsourced threat is a rumour.
- **Never report a CVE without mapping it to a local version.** "There is a CVE
  in OpenSSL" is not actionable; "openssl@3 3.6.4 is affected by X, fixed in
  3.6.5, which your formula does not yet ship" is.
- **Cap at 2 searches per run** (was 4 before VUL-01 became deterministic). If
  the budget is spent, stop and say so.
- **Offline is a valid outcome:** mark `VUL-*` as `unverified`, do not assume
  safety, do not fail the whole run.
- Every accepted finding becomes a dated line in `local/maintenance-log.md` with
  the action taken or the decision to accept the risk.

### 9. How the checklist evolves

This is the mechanism the user asked for: the checklist must get smarter over
time.

**When to add a check:**

- a new fact about the machine is learned (a path, a service, a version) → a
  `CFG-*` or `SRV-*` row;
- an incident costs more than 10 minutes to diagnose → the detection becomes a
  row;
- a hardening item from `local/hardening-and-maintenance.md` is completed → its
  *regression* check becomes a row (completed hardening must not silently undo);
- a vulnerability affects the machine → a `VUL-*` row that catches the *class*,
  and a `CFG-*` row pinning the fixed version;
- a lesson in `local/maintenance-log.md` §Lessons learned implies something is
  detectable → a row.

**How to add it:** pick the next free ID in the domain; fill every column; state
the pass condition as a literal expected output, not a vibe; mark it `auto` or
`manual`; add a line to the changelog (§14) with date, ID, and provenance
(incident, lesson, CVE, or user request).

**How to retire it:** set the row's status to `retired` with the date and
reason. Never delete a row — a future agent must be able to see that a check
existed and why it went away. Never reuse an ID.

**Pruning rule:** if a check has been `retired` or `unverified` for 90 days,
either fix it or drop it. A checklist full of dead weight stops being read.

**After a completed hardening task:** convert the manual checkbox into an
automatic regression check the same week, otherwise the setting will drift back
(this already happened once — the firewall was off at 17:50 and on at 18:25).

### 10. Report template

`reports/YYYY-MM-DD.md`:

```markdown

## Daily check — YYYY-MM-DD HH:MM

**Verdict:** OK | ATTENTION | ACTION REQUIRED
**New since last run:** <n> · **Open:** <n> · **Unverified:** <n>

### Needs action (P0/P1)

| ID | Finding | Since | Command | Recommendation |
|---|---|---|------|---|

### Watch (P2)

| ID | Finding | Since | Recommendation |
|---|---|------|---|

### Changed since yesterday

- SEC-04 firewall: on → off

### Unverified

- SEC-11 recovery key: needs `sudo fdesetup haspersonalrecoverykey`

### Environment

disk 63 GB free (85%) · swap 16.5/17.4 GB · load 8.6 · uptime 65 d · outstanding: 1 formula
```

### 11. State schema

`state/daily-agent.json`:

```json
{
  "version": 1,
  "runs": [{ "at": "2026-11-29T08:00:12Z", "verdict": "ATTENTION", "durationSec": 42 }],
  "checks": {
    "SEC-04": { "status": "pass", "signature": "SEC-04:pass:enabled",
                "since": "2026-11-28", "consecutiveFailures": 0, "notifiedAt": null }
  },
  "baseline": {
    "listeners": ["127.0.0.1:8384", "…"],
    "launchAgents": ["homebrew.mxcl.syncthing.plist", "…"],
    "loginItems": ["Proton Mail", "…"],
    "versions": { "python3": "3.15.2", "node": "26.13.1", "brew": "7.0.13" },
    "doctorAllowlist": ["Command Line Tools", "icu4c@78", "Root certificates"]
  },
  "manualFacts": { "filevaultRecoveryKey": null, "secureToken": null,
                   "lastRestoreTest": null, "opensslDecision": "open" }
}
```

State is disposable in principle — if it is lost, the agent rebuilds the
baseline and says so in the report. It must never be the only copy of anything
that matters.

### 12. Scheduling

Two facts decide the shape, and both were measured live:

- launchd does **not** fire a missed `StartCalendarInterval` job for the time
  the Mac spent powered off. A daily 08:00 job on a laptop shut at 08:00 does
  not run that day — and it does not "catch up" on the next boot.
- a sleeping Mac defers the job to wake, which is acceptable.

So the job is **hourly and dumb**, and the decision lives in shell where it can
be tested: `bin/schedule.sh due` answers *what* is owed.

**Two independent cadences**, because the two halves cost different things: the
checks are free, the analysis is not.

| Cadence | Runs | Cost | Config key |
|---|---|---|---|
| `checks` | stage 1 only — `bin/daily-check.sh` | free, ~30 s of shell | `schedule.checks` |
| `agent` | stage 1 + stage 2 — the Vibe analysis | tokens (a real run: 213k) | `schedule.agent` |

Each is `off`, `daily`, `weekly` or `monthly`, so the useful shape pairs a
frequent cheap half with a rare expensive one: **checks daily, analysis
weekly**. An `agent` run covers its `checks` window too, so the cheap cadence
never double-runs after an expensive one.

| Piece | Path | Job |
|---|---|---|
| launchd job | `~/Library/LaunchAgents/local.mymac.health.plist` | hourly tick (`StartInterval` 3600), `RunAtLoad` false |
| wrapper it calls | `bin/scheduled-run.sh` | `due` → `full` (stage 1+2) or `checks` (stage 1, `--no-agent`) |
| the decision | `bin/schedule.sh due` | both windows + quiet hour, from `config.json` and `state/last-run.json` |
| the record | `state/last-run.json` | `checks` and `agent` blocks with their own date/week/month |

One real run per window, whenever the machine is next awake: off overnight and
back on at 09:10, the 09:00 tick runs it. Nothing is lost by being off, and
nothing double-fires, because a completed run rewrites `state/last-run.json`.

`status: failed` (stage 2 broke) still counts the checks it completed and leaves
the agent owing a retry, so the next tick tries again instead of skipping the
window. A manual `./run.command full` or `check` records the same way — a manual
run and a scheduled run are indistinguishable afterwards.

`schedule.hour` (default 8) is a quiet-hour floor for both, not a trigger:
nothing starts before it.

```bash
./run.command schedule                       # status, then both cadences
bin/schedule.sh install --checks daily --agent weekly --hour 9
bin/schedule.sh due                          # exit 0 = run now; prints the mode
bin/schedule.sh status                       # plist, loaded, both cadences, due
bin/schedule.sh remove                       # bootout + delete the plist
```

Installing is a user action (it creates a persistent background job), and it
writes both cadences into `config.json` so every reader agrees. Both `off` is
refused: it would install a job that can never do anything.

**Stage 2 needs `--approval-policy auto-approve`** because nobody is there to
answer a prompt. That is a real trade-off, mitigated by: a prompt that forbids
`sudo` and any change to the machine, a 15-turn / 900-second budget, and writes
confined to `reports/`, `state/`, `logs/` and one log entry.

<!-- keep the cost-controls subsection that follows -->

#### Cost controls (measured on 2026-11-28, `bin/daily-run.sh`)

The primary place for these values is now `config.json` (copy
`config.example.json`); the environment variables still win over it, so tuning a
single run needs no file edit:

| Variable | Default | Why |
|---|---|------|---|
| `MYMAC_AGENT_MODEL` | `mistral-large-4-0` | measured, not guessed — see the comparison below. The analysis must not inherit your interactive model; change it with `./run.command models`, which lists what this build offers |
| `MYMAC_AGENT_THINKING` | `low` | must be a level the model accepts, or the API refuses the run with HTTP 400: `mistral-large-4-0` takes low/medium/high, `mistral-medium-3.5` takes off/high, GLM Flash takes low/high/max |
| `MYMAC_AGENT_TOOLS` | `read_file write_file bash connector_web_search_web_search` | tool schemas are resent on every request, so the allowlist is a direct input-token saving — and it keeps skills, subagents, cron and `ask_user_question` out of an unattended run. A name the build does not expose is dropped with a warning, so the agent believed it had a search tool it did not have |
| `MYMAC_AGENT_MAX_TURNS` | `15` | a real run reached step 6 of 6 at turn 10 and was cut off; narration costs a turn each time |
| `MYMAC_AGENT_MAX_TOKENS` | `400000` | cumulative run budget; exhaustion exits non-zero and the wrapper sends one P1. Measured 2026-11-29 on a real run: 213,737 input tokens over 10 turns — every request re-sends the project context and the tool schemas, so ~20k per turn is the floor and a 60,000 budget stopped every run at the second request |

The stage-2 prompt is part of the budget too: it names the three files to read,
forbids exploration, and forbids re-measuring facts stage 1 just produced.
`VUL-01` removed the largest remaining search — the Apple release check is now
one SOFA request, and the prompt forbids searching Apple's pages or the KEV
catalogue for macOS itself.

#### Model choice, measured (2026-11-29)

`bin/bench-models.sh` runs stage 2 once per model on **identical input** — one
checks JSON, the same prompt, the same 15 turns / 400,000 tokens / 900 s, the
same
tool list — and records what the CLI's own `--output-dir` export reports.
Quality
is `bin/score-report.sh` on the report each model actually wrote. Seven runs:

| Model | Thinking | Wall | Total | Cached | % cached | Out | **Not cached** | Score | Note |
|---|---|---|---|---|---|---|---|---|---|
| `mistral-large-4-0` | low | 30 s | 211,936 | 182,272 | 86.0% | 2,382 | **29,664** | 79 | fastest |
| `zai-glm-5-3` | low | 45 s | 207,376 | 176,064 | 84.9% | 5,735 | **31,312** | 96 | **shipped default** |
| `deepseek-v4-1-flash-1017` | off | 88 s | 310,743 | 279,296 | 89.9% | 5,546 | **31,447** | 88 | previous default |
| `deepseek-v4-1-flash-1017` | none | 51 s | 222,923 | 183,168 | 82.2% | 6,376 | **39,755** | 92 | same model, other level |
| `mistral-medium-latest` | none | 125 s | 423,068 | 354,048 | 83.7% | 19,041 | **69,020** | 91 | **over budget → exit 3** |
| `zai-glm-5-3-flash` | low | 39 s | 221,905 | 150,912 | 68.0% | 3,094 | **70,993** | 96 | default for one hour, 17:40–17:5x |
| `zai-glm-5-3-flash-vibe-free` | — | 2 s | 0 | 0 | — | 0 | — | — | **not offered by the API** |

**Read the not-cached column, never the total.** Cache hits are billed at a
discount, so the cheapest-looking run can be the dearest one: GLM Flash totals
221,905 against DeepSeek's 222,923 (a tie) and then spends **70,993 uncached
against 39,755** — more than twice the real tokens, because it needs more
turns and
re-pays the context each time. A high cache rate is not a virtue; a model that
reaches the answer in fewer turns caches less *and* spends less.

**The default is `zai-glm-5-3` — and this time the table and the user agree.**
Chosen 2026-11-29 after a first user pick (`zai-glm-5-3-flash`) was revisited
on
the full table: the non-flash model is cheaper on **both** token columns —
lowest
total, lowest uncached spend (31,312 against the flash variant's 70,993 and
DeepSeek's 31,447) — at the same score and 6 s slower. Nothing measurable
favours
the flash variant, so the recommendation and the shipped default are the same
thing. Thinking is `low`, this model's floor: it accepts only low/high/max, so
`off` is not available and `none` is not a level it lists.

Mistral Large wins on wall-clock (30 s) and loses on score (79) — take it when a
report you will read by hand matters more than the last 17 points. Mistral
Medium
3.5 is the one model here that **cannot finish inside the shipped budget**: it
needed 423,068 tokens and 125 s for work DeepSeek did in 222,923 and 51 s, and
the
run exited 3. That is the budget doing its job, not a model defect — but it
means
Medium is only usable with `MYMAC_AGENT_MAX_TOKENS` raised.

`zai-glm-5-3-flash-vibe-free` is advertised by the CLI's cached catalogue and
refused by the API ("Unknown model … Available: deepseek-v4-1-flash-1017,
mistral-large-4-0, mistral-medium-latest, zai-glm-5-3, zai-glm-5-3-flash").
That is
why `bin/models.sh check` exists and why the installer now **refuses** a choice
whose probe fails instead of saving it with a warning.

**Honest limits.** One run per model except DeepSeek (three), so the table shows
order of magnitude, not precision; the hosted models all report `cost_usd:
0.0`, so
token count is the price proxy; cached input is billed at a discount rather than
free, and at a 10% discount Large and GLM 5.3 both beat DeepSeek's total; and
every
number is a full run of *this* prompt on one machine's data — a different Mac
moves them.

`bin/score-report.sh` grades a report on structure (the §10 sections),
provenance (names its checks file, the health score and the status page),
coverage (names the `warn`/`fail` IDs the JSON holds), facts (carries their
values), precision (cites no undefined ID), counts (repeats the JSON's totals)
and action (a P0/P1 row carries a command). A rubric, not a judge of prose.

The lesson outlives the winner: a conversation about model cost is worthless
without `--output-dir`. Every run writes `logs/usage/export.json` and one
`usage model=… tokens in=… out=… cached=…` line, so the next comparison is a
grep.

Still to verify at install time, not assume:

- **Credentials come from the macOS Keychain** ("Reading API keys from the macOS
  Keychain"). A LaunchAgent runs in the user's GUI session, so this works while
  the login keychain is unlocked; if it is locked, stage 2 fails and the wrapper
  sends one P1. Verify on the first unattended run before trusting the schedule.
- whether a notification fired from launchd is attributed sensibly (if not,
  install `terminal-notifier` and swap the last line of `bin/notify.sh`);
- that an hourly tick after a long sleep does not double-fire: `due` must be
  idempotent, which `state/last-run.json` makes it — verify from
  `logs/scheduled.log` on the first wake;
- budget exhaustion exits non-zero: the wrapper treats that as "incomplete run"
  and sends one P1, it does **not** mean the machine is unhealthy.

**Alternative:** a Vibe cron schedule (`0 8 * * *`) while a session is live.
Simpler, but it silently does nothing when the session is not running —
unacceptable for the "every day" promise, so it is the fallback, not the
default.

### 13. Open decisions for the user

Answered by building it: the notification channel is macOS `osascript` (tested,
works); stage 1 and stage 2 are separate processes with a JSON contract.

Still open:

1. ~~Install the launchd job?~~ **answered 2026-11-29:** installed via menu
   option 14 — hourly tick, label `local.mymac.health`.
1. **Delivery time** — 08:00 local, or on first wake after 08:00?
2. ~~Tool restriction~~ **answered 2026-11-28:** the tool names are confirmed
   and the unrestricted default is gone — stage 2 runs with `--enabled-tools
   read_file write_file bash connector_web_search_web_search`. What
   remains open is only whether
   `--approval-policy auto-approve` is acceptable for an unattended run, given
   the prompt forbids `sudo` and writes are confined to `reports/`, `state/` and
   `logs/`.
1. **Digest appetite** — one message/day maximum, or a weekly P2 digest instead?
2. **Scope** — one Mac only, or other machines too? (Currently: one Mac;
   each additional machine gets its own clone of this repo.)
1. **Vulnerability breadth** — Apple + KEV + Homebrew only, or add NVD per
   installed package? (Currently the three; NVD mapping is noisy on a
   208-formula install.)
1. **Retention** — keep reports forever, or rotate after 90 days? (Currently:
   forever, they are small and they are the audit trail.)

### 14. Changelog of this checklist

- 2026-11-30 — **SEC-14's table is now data: `dns-providers.yaml`.** The
  curated addresses moved out of the bash case statement into a YAML file
  contributors edit (one entry per provider variant: addresses, anycast,
  DoH endpoint, what it blocks, source). `bin/dns-classify.py` reads it with
  a deliberately strict parser — the repo has no PyYAML dependency — and any
  malformed edit fails loudly, so the check degrades to `unverified` instead
  of misclassifying. T-53 now keeps the YAML and `docs/dns-providers.md` in
  sync (addresses, the NextDNS anycast, every DoH endpoint) through the same
  parser the check uses. CONTRIBUTING documents the data-driven-check
  pattern. No verdict, threshold or address changed.

- 2026-11-30 — **SEC-14's `info` verdict now says what to do.** An
  unrecognized resolver reads "not on the known-providers list — verify they
  filter malware/phishing", pointing at `docs/dns-providers.md` and the
  AdGuard KB, instead of only stating the machine cannot verify. The doc
  gained an *If your resolver is not on this list* section: look it up in the
  reference directories, ask whoever runs it, or switch to a known filtering
  address — plus the bar for proposing a new entry (plain port-53 addresses,
  a statement of what it blocks, a source link). No verdict semantics
  changed; the list is curatorial, not authoritative, and the check says so.

- 2026-11-29 — **Every provider row now carries its protection address.** The
  standalone DoH table merged into the main filtering table as a *DoH
  endpoint* column: one row = the plain-DNS IPs *and* the encrypted endpoint
  to configure, with `—` where the endpoint was not verified. CERT Estonia
  and CIRA Protected gained their endpoint links in the not-yet-classified
  note, so a reader can act on them today. T-53 unaffected: endpoint URLs are
  links, not classifier addresses.

- 2026-11-29 — **DoH endpoints documented; the curl DoH wiki reviewed.** The
  curl wiki is a directory of encrypted endpoints, not plain-DNS resolvers,
  so it adds nothing SEC-14 could classify — but `docs/dns-providers.md` now
  carries a DoH table for the providers the check already classifies
  (Quad9, Cloudflare, CleanBrowsing, AdGuard, OpenDNS, ControlD, NextDNS,
  DNS4EU, Ali), for readers configuring filtering in a browser, router or
  profile. CERT Estonia and CIRA Protected stay unclassified (no verified
  plain-DNS addresses); the wiki's small community resolvers were rejected
  as a foundation for a deterministic check — the wiki itself warns its
  entries end up on blocklists. T-53 hardened: URL spans can no longer fake
  an address.

- 2026-11-29 — **The provider table is now a document:
  `docs/dns-providers.md`.**
  Every resolver SEC-14 classifies gets a row with its variant, IPv4/IPv6
  addresses, what it blocks and the source that vouches for it — the curated
  table was auditable only by reading the case statement. The code
  (`dns_class`) stays the source of truth; the new T-53 fails if the document
  and the code list different resolvers, so the page cannot drift. The §5 row
  links to it; the repo map (AGENTS.md, README) lists it.

- 2026-11-29 — **SEC-14's curated table widened to the AdGuard DNS providers
  KB** (<https://adguard-dns.io/kb/general/dns-providers/>), malware/phishing
  focus only. Filtering entries added: OpenDNS Standard (malware protection —
  the page verifies what the earlier revision could not), CleanBrowsing Adult,
  AdGuard Family, Comodo Secure, ControlD block-malware variants (`76.76.2.1`–
  `.3`), 360, Ali DNS, dns0.eu default tier, DNS4EU Protective, Yandex Safe.
  Non-filtering entries added: OpenDNS Sandbox, ControlD non-filtering, Yandex
  Basic, AdGuard unfiltered corrected to `94.140.14.140`/`94.140.14.141` (the
  `.15.140` guess was wrong). Providers without plain port-53 addresses
  (BebasDNS, DeCloudUs, Mullvad, DoT-only privacy resolvers) are deliberately
  absent: they cannot appear in `scutil --dns`. T-52 grew to fourteen cases;
  the §5 row now names the table's source instead of enumerating every IP —
  the exact addresses live in the check, one source of truth.

- 2026-11-29 — **SEC-14 generalized: DNS resolvers are classified, not just
  counted.** The old pass condition (`grep -c 127.0.0.1`) only recognised a
  local NextDNS proxy, so a machine pointed straight at Quad9 read `warn`.
  Every `scutil --dns` nameserver is now classified against a curated table
  (Quad9, Cloudflare Security/Family, CleanBrowsing Security, AdGuard DNS,
  OpenDNS FamilyShield, the NextDNS app's `127.0.0.1`, NextDNS anycast
  `45.90.28.0/22`; known non-filtering: Google, plain Cloudflare, Quad9 and
  AdGuard unfiltered). All filtering/local → `pass`; any known non-filtering
  → `warn`; private or unrecognized → `info` — a router or a DoH profile
  hides its upstream, which the machine cannot verify. `MYMAC_SCUTIL_DNS` is
  the offline test seam; T-52 pins eight cases; the §5 row is regenerated.

- 2026-11-29 — **Documentation de-personalized for publication.** The "owner"
  role is renamed to "user"/"you" across docs and scripts, the voice is
  rewritten ("this Mac" → "the machine"/"your Mac"), historical entries are
  generalized (machine-identifying builds and platform codes removed),
  `local.example/owner-preferences-and-decisions.md` is renamed to
  `user-preferences-and-decisions.md` and `state/owner-confirmations.txt` to
  `user-confirmations.txt`. No check, threshold or command changed.

- 2026-11-29 — **SEC-11 and SEC-12 now read the user's confirmation record.**
  Both checks need root, so the user confirms out-of-band
  (`sudo fdesetup haspersonalrecoverykey` → `true`;
  `sudo sysadminctl -secureTokenStatus` → `ENABLED`) and the dated answer goes
  into `state/user-confirmations.txt` (gitignored). The check emits `pass`
  when a dated line for its ID exists, `unverified` otherwise — the spec always
  said "recorded in state by user"; the script now performs it. First record:
  both confirmed 2026-11-29. Re-confirm after each OS upgrade.

- 2026-11-29 — **The model default is `deepseek-v4-1-flash-1017`, chosen by
  measurement.** Four full runs of this script: DeepSeek 238,677 tokens /
  27,477 uncached / 42 s / 95 points; Mistral Large 129,876 / 27,476 / 22 s /
  92; Mistral Medium 308,203 / 45,803 / 60 s / 90; GLM Flash 159,430 / 63,814 /
  62 s / 95. Cost ties the first two to within one token, so the report score
  decides, and Large is the pick when wall time matters. The earlier GLM was
  overturned by the uncached column: a high cache rate flatters a model that
  needs more turns. `bin/score-report.sh` makes "better report" a number —
  structure, provenance, coverage, facts, precision, counts, action — and it
  showed quality does **not** discriminate: all four land in 90–95.

- 2026-11-29 — **The stage-2 model is now a measurement, with a picker.**
  Three real runs of this script with the same budget: `zai-glm-5-3-flash`
  159,430 tokens (62 s, finished), `deepseek-v4-1-flash-1017` 313,967
  (42 s, finished), `mistral-medium-3.5` 217,343 (cut at turn limit). GLM
  Flash is the default. `bin/models.sh` reads the build's own catalogue
  (`~/.vibe/model_catalog_cache.json`) so the installer never hardcodes a
  name that has been retired, and `./run.command models` / menu 14 ask which
  one to use, with a one-call probe. `--output-dir` now records usage per
  run into `logs/usage/` and one line in the log, so cost is visible after
  the fact. Also fixed by the 12:53 analysis: `BKP-02` printed
  "0.0% of 0 GiB" before `tmutil` reported a size — it now says "size not
  yet reported".

- 2026-11-29 — **Two cadences, because the halves cost different things.**
  `schedule.period` forced the free checks and the token-burning analysis
  onto the same rate, so the only choice was "daily with tokens" or nothing.
  Now `schedule.checks` (off/daily/weekly/monthly, stage 1, free) and
  `schedule.agent` (off/daily/weekly/monthly, stage 1+2, tokens) run
  independently, and `due` answers `full` or `checks` so the wrapper knows
  which one to start. `state/last-run.json` records the two windows
  separately: an agent run covers its checks window, a failed stage 2 keeps
  the agent owing while the checks it completed still count. Defaults are
  checks daily, agent off — no tokens without an explicit choice — and both
  off is refused at install.

- 2026-11-29 — **Stage 2 could not run at all.** The shipped defaults were
  `--thinking low` with `mistral-medium-3.5`, which rejects that level with
  HTTP 400 (`supported values: high, none`), and `--enabled-tools web_search`,
  a name this Vibe build does not expose — it is
  `connector_web_search_web_search`, and the bogus one was dropped with a
  warning, so the analysis believed it could search when it could not. Both
  defaults are now `off` and the real tool name, verified against the CLI
  (the model normalises to `mistral-medium-latest`, whose levels are
  `off|high`; `none` is accepted but warns). Found by running menu
  10 for the first time; `state/last-run.json` recorded `failed`, which is
  exactly what the hourly tick needed in order to retry.

- 2026-11-29 — **§12 is implemented, not aspirational.** The section
  documented a `StartCalendarInterval` job that was never installed, under
  three different names (`local.mac-health.daily`,
  `local.mymac.daily`, `local.mymac.daily`), with an install `cp` line that
  copied a plist that did not exist. `bin/schedule.sh` + `bin/scheduled-run.sh`
  now build and run a job labelled `local.mymac.health` that ticks **hourly**
  and only runs when `due` says the period is owed — because launchd drops a
  missed calendar job for time the Mac spent off, so a fixed 08:00 promise was
  a promise the machine broke whenever it slept or shut down. Period is
  `schedule.period` (daily|weekly|monthly); `state/last-run.json`, written by
  `bin/daily-run.sh`, is the record — a failed run leaves it due, and a manual
  run counts the same as a scheduled one. Menu option 14 manages it, and a
  clean `full` run now asks which period to keep.

- 2026-11-29 — **CFG-04 is a real check now.** It advertised "additions to
  the allowlists (listeners, agents, doctors)" with a "diff vs state" command
  while the code emitted `df -h` disk free — a duplicate of HLT-01 behind a
  row that read as reviewed. `bin/allowlist.sh` now builds the three sets
  (TCP listeners as `comm:port`, launchd plists by basename across all three
  surfaces, `brew doctor` warnings), diffs them against
  `state/allowlists.json`, and CFG-04 reports `pass` when stable, `warn` with
  the new entries named, `info` when entries disappeared, and `unverified`
  when no baseline exists — never a pass nobody measured. The baseline moves
  only when the user blesses it (`bin/allowlist.sh bless`), which is the
  review loop the row always claimed. `brew doctor` is captured once and
  shared with UPD-05. **SRV-03** was the same lie in a quieter form: its row
  promised "diffed vs baseline" and its pass condition "only
  known/allowlisted", but it emits a count. It is now labelled what it is — a
  P3 census — and points at CFG-04 for the diff.

- 2026-11-29 — BKP-02 stops lying about backups. It reads `tmutil status`
  first: a backup that is running (a first backup included) is reported as
  `first backup in progress, N% of M GiB` with expected `complete`, instead of
  the old `fail none` / "no backups found at all" while a copy was underway.
  `tmutil latestbackup` needs Full Disk Access and exits 80 without it, so any
  non-zero exit is now `unverified` with the fix named (grant Full Disk Access
  to the terminal), and `fail none` is reserved for a readable
  "no backup and nothing running".

- 2026-11-29 — SEC-04/SEC-05/SEC-06: the Command and Recommendation cells now
  carry the full path `/usr/libexec/ApplicationFirewall/socketfilterfw`. No bare
  `socketfilterfw` exists on `PATH`, so the old text failed with "command not
  found" when pasted (user report). The emitted rows print the same path, and
  §5 gained the rule that commands must be copy-pasteable.

- 2026-11-29 — **SEC-06 gained per-path acceptance.** 20 of 21 orphaned rules
  were removed live, but the 21st — an OneDrive File Provider `.appex` rule —
  turned out to be **identifier-keyed**: `--remove` is a silent no-op in every
  path form, the GUI delete reverts, and a daemon restart does not clear it.
  Research (Apple SE, macrumors, Apple Communities) confirms the editing code
  only works on path-based entries; only a full firewall reset clears the rest.
  `state/firewall-orphan-acceptances.txt` now holds accepted orphans (decoded
  path, exact match, one per line); the check skips those, still warns on any
  new orphan, and the pass value shows the accepted count. §5 row and §5.1
  (trap 4, and why `status-report.sh --accept SEC-06` is the wrong tool here)
  updated.

- 2026-11-29 — **SEC-05 pass condition fixed: the machine was right, the check
  was wrong.** The check grepped `--getstealthmode` output for `enabled`, but
  that flag prints `Stealth mode is on` on the machine's macOS version —
  `enabled` is what `--getglobalstate` prints. So SEC-05 read `warn disabled`
  even with stealth on, surfaced when stealth mode was enabled and the row
  refused to move. The grep now accepts `enabled|mode is on`, and the §5 pass
  condition records the real output. Verification: after the fix the row reads
  `pass enabled` on a machine where `--getstealthmode` prints "Stealth mode is
  on" and `--getstealthmode off` still matches neither pattern.

| Date | Change | Provenance |
|---|---|------|---|
| 2026-11-28 | v1 created: **48 checks** (SEC 16 · UPD 6 · VUL 5 · HLT 8 · BKP 4 · SRV 5 · CFG 4), thresholds, severity model, evolution protocol | user request |
| 2026-11-28 | **v2: two-stage architecture.** Stage 1 built as `bin/daily-check.sh` (41 machine checks, JSON + log, exit 0/1/2/3, ~2 min); stage 2 specified in `prompts/daily-agent.md`; `bin/daily-run.sh` sequences both; `bin/notify.sh` proven to deliver | user: "script that logs, then an agent that validates and researches" |
| 2026-11-28 | SEC-13 counts `^subject=` only — it was double-counting each root as subject+issuer (4 instead of 2) | first stage-1 run |
| 2026-11-28 | SEC-06 rewritten for `[[ ]]`: **bash 3.2 cannot parse `case` inside `$( … )`** | stage-1 would not start |
| 2026-11-28 | **VUL-01 implemented** as a SOFA lookup (`sofafeed.macadmins.io/v2/macos_data_feed.json`): installed version **and build** vs the newest release, plus CVE and actively-exploited counts. Stage 1 now makes one outbound request beyond `softwareupdate`; offline degrades to `unverified` | `docs/prior-art.md` §1; same-version-different-build drift found live |
| 2026-11-28 | Stage-2 research budget cut from 4 searches to **2** — VUL-01 no longer needs a search | consequence of the row above |
| 2026-11-28 | Score, delta and accepted risks added to `bin/status-report.sh`; accepted rows leave the action list and the score but are always counted on screen | `docs/prior-art.md` §2–§4 |
| 2026-11-28 | Repo split: `local/` (machine data) gitignored, `local.example/` committed; everything the user reads is English | user request |
| 2026-11-28 | **Audit fixes:** `HLT-01` now computes from `df -k` raw blocks (df -h rounded 13.0% free up to "15/pass"); `HLT-08` actually warns above 2× cores (single sample); `SRV-03` counts with `ls -1 \| wc -l` — splitting on spaces miscounted filenames containing spaces (measured 10 vs 8); `CFG-02` was emitted twice (42 rows, 41 IDs) — now one row, 42/42; `SEC-16` implemented as a measurement; SOFA distinguishes unreachable from invalid JSON | full project audit, user request |
| 2026-11-28 | **+21 checks borrowed from macAssay's `docs/CHECKS.md`** (all verified unprivileged first): SEC-17 screen lock (`sysadminctl` prints to stderr — learned live), SEC-18 boot-args, SEC-19 LSQuarantine, SEC-20 library validation, SEC-21 authenticated root, SEC-22 world-writable apps, SEC-23 `DYLD_INSERT_LIBRARIES`, SEC-24 login hook, SEC-25 `/etc/hosts`, SEC-26 system proxy, SEC-27 crontab, SEC-28 UID-0 besides root, SEC-29 sudoers hygiene (names/modes only), SEC-30 tunnel procs, SEC-31 debug ports, UPD-07 third-party taps, UPD-08 Homebrew env, HLT-09 panics, HLT-10 Jetsam, BKP-05 AutoBackup, BKP-06 local snapshots; SEC-15 extended to credential-file modes (`stat` only). Stage 1 now **63 checks, ~19 s**; `docs/checks.md` is generated from this table by `bin/list-checks.sh` | `docs/prior-art.md` §macAssay; user request |

| 2026-11-28 | §5 tables gained **Recommendation** and **Fix by** columns (all 69 rows); status report blocks and ACTIONS are now markdown tables with header rows; `docs/checks.md` and the HTML report carry the same columns; `bin/list-checks.sh` validates the metadata (T-12) | user request |

| 2026-11-28 | §5 tables gained **Why** and **Links** columns (all 69 rows, links curl-checked); report tables and ACTIONS show them; HTML renders links as anchors; `mdm_enrolled` now reads `profiles status -type enrollment` so a personal Mac shows `ℹ not enrolled` (a fact) instead of `? unknown` — `?` is reserved for genuinely unreadable values | user request |

| 2026-11-28 | **Measurement corrections found by the final audit:** BKP-06 counts `com.apple.TimeMachine` lines instead of `wc -l` (tmutil's "Snapshots for disk /:" header made one phantom snapshot); SEC-24 reads `/Library/Preferences/com.apple.loginwindow` (the bare domain read the *user* domain, blind to a real system hook) and its remediation command now carries the same path; SEC-27 treats a comments-only crontab as a pass instead of warning with `0` entries; BKP-02 emits `unverified` when `tmutil latestbackup` returns a path with no timestamp instead of going silent; SEC-09's listener regex drops the dead `0.0.0.0:[` alternative (lsof prints `*:` for both wildcards; both patterns counted 6 here, so no behaviour change) | final code audit |

| 2026-11-29 | **VUL-01 no longer compares builds across Mac families** — *superseded by the row below, which is the live contract (device-scoped: pass / info / warn / fail / unverified).* A same-version/different-build result is `info` instead of `warn`. Apple ships one build per hardware family for the same version — `gdmf.apple.com/v2/pmv` lists three 27.2.1 assets at once, each scoped by `SupportedDevices` — so SOFA's `Latest.Build` is whichever posted last, not the build a given Mac receives. The row was telling a machine that System Settings correctly called up to date to install a full OS reinstall. Version-level drift, and a newer version carrying exploited CVEs, still `fail` | the report demanded an update the OS said was already installed; verified against Apple's asset catalog |
| 2026-11-29 | **`VUL-01` now scopes the build to the machine's platform code.** The severity fix left the comparison wrong: `.Latest.Build` is whichever asset posted last, not the build a given Mac receives, so `pass` was unreachable. Expected is now the build SOFA files under the machine's `SupportedDevices`; another family's build for the same version is `info`, an older release's build for this family is `warn`/`fail`, an unlisted build is `unverified`. §5 row and US-02 rewritten, `docs/checks.md` regenerated | manufactured drift no install could clear; the row read as a P0 for a machine System Settings called current |
| 2026-11-29 | **Stage-2 default is now `zai-glm-5-3-flash` at thinking `low`** — user decision, taken against the measured table above, which argues for `zai-glm-5-3` (same uncached spend as DeepSeek, better score) and against the flash variant (2.3× DeepSeek's uncached tokens for the same score). Recorded because a decision that contradicts its own evidence is the one that needs writing down. Every pinned default moved with it: `daily-run.sh`, `models.sh`, `effective-config.sh`, `run.command`, both config files, REQ-AGT-03, README | cost of a manual report was judged worth 2.3× the unattended spend |
| 2026-11-29 | **Stage-2 default is now `zai-glm-5-3`.** The earlier pick (`zai-glm-5-3-flash`) was revisited on the full table: the non-flash model is cheaper on both token columns (lowest total 207,376, lowest uncached 31,312) at the same score and 6 s slower, so nothing measurable favours the flash variant. The switch was confirmed the same day | `bin/effective-config.sh` shows `agent.model zai-glm-5-3`; T-41 pins the thinking default as a level the CLI accepts |
| 2026-11-29 | **SEC-05 measured the wrong string.** `--getstealthmode` prints `Stealth mode is on`, not `enabled` (that is `--getglobalstate`), so the row read `warn disabled` with stealth on. Grep now matches `enabled\|mode is on`; §5 pass condition records the real output | stealth mode was enabled and the row did not move (`warn disabled` at 18:33 vs `Stealth mode is on` from the same flag) |
<!-- Append a row for every check added, retired, or re-thresholded. -->

