# Hardening and Maintenance — <your Mac>

Personal checklist. Every item carries the exact command and the expected
result, so it can be run without thinking. Tick boxes as you go; never delete an
item — strike it with a dated note instead.

**At a glance:** double-click `run.command` and choose **1** (or `./run.command
status`). It prints the security, backup and performance state, plus this
checklist's progress per phase.

> Commands with `sudo` need your password. The agent has no passwordless sudo,
> so it prints those and you run them.

## Phase 0 — After an OS update

- [ ] `sw_vers` → the new version and build are visible
- [ ] `csrutil status` → `System Integrity Protection status: enabled.`
- [ ] `spctl --status` → `assessments enabled`
- [ ] `fdesetup status` → `FileVault is On.`
- [ ] `/usr/libexec/ApplicationFirewall/socketfilterfw --getglobalstate` →
  `enabled`
- [ ] `softwareupdate --list` → nothing important left

## Phase 1 — Backup (do this before any hardening)

- [ ] A destination exists: `tmutil destinationinfo`
- [ ] A backup completed: `tmutil latestbackup` returns today's date
- [ ] A restore was actually tested, once

## Phase 2 — Hardening

- [ ] Firewall stealth mode on: `sudo
  /usr/libexec/ApplicationFirewall/socketfilterfw --setstealthmode on`
- [ ] Firewall rules audited; orphaned ones removed
- [ ] Remote login off if unused: `sudo systemsetup -getremotelogin`
