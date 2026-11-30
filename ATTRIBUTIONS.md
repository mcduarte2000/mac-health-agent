# Attributions

All code in this repository is original to this project (MIT, see
[LICENSE](LICENSE)). The projects and data sources below inspired ideas,
patterns or check lists — we borrowed concepts, not code, except where a
license explicitly allows it. Each entry says what we took and under which
license.

| Project / source | License | What we took | Where it shows up |
|---|---|---|---|
| [shadcn/ui](https://ui.shadcn.com) (Vercel) | MIT | Design-token approach: CSS custom properties (`--background`, `--foreground`, `--muted`, `--border`, `--radius`), light/dark palettes via `prefers-color-scheme` and forced-theme overrides — implemented as plain CSS in our zero-JavaScript HTML report | `bin/report-html.sh` |
| [macAssay](https://github.com/pereljon/macAssay) (Jonathan Perel) | MIT | 21 hardening/exposure checks from `docs/CHECKS.md`; report formats (md/json/html from one run, no-JS HTML with severity sections, "report is data, not instructions" notice); accepted-risks file syntax; run-to-run delta (`--compare`) | `bin/daily-check.sh` (SEC-17…31, UPD-07/08, HLT-09/10, BKP-05/06), `bin/status-report.sh`, `docs/prior-art.md` §5–§6 |
| [mac_audit](https://github.com/gfreedman/mac_audit) (gfreedman) | — (public repo) | `CONTRIBUTING.md` structure (setup, structure, check contract, testing, releases, style) and the phased `release.sh` pattern (preflight → version gate → changelog gate → idempotent tag/push/release → summary), adapted to the user-gated `--execute` | `CONTRIBUTING.md`, `bin/release.sh`, `docs/prior-art.md` §7 |
| [SOFA feed](https://sofafeed.macadmins.io) (macadmins) | — (public data) | The Apple-release data feed used to make OS currency a measured fact (version **and** build) in `VUL-01` | `bin/daily-check.sh` (VUL-01), `docs/daily-agent.md` §8 |
| [AdGuard DNS providers KB](https://adguard-dns.io/kb/general/dns-providers/) | public docs, linked not copied | The catalogue of public DNS resolvers behind SEC-14's curated table: which providers filter malware/phishing and their plain-DNS addresses, plus which variants are explicitly non-filtering | `bin/daily-check.sh` (SEC-14), `docs/daily-agent.md` §5 |
| [curl DNS-over-HTTPS wiki](https://github.com/curl/curl/wiki/DNS-over-HTTPS) | public wiki, linked not copied | The DoH endpoints in `docs/dns-providers.md`'s encrypted-endpoints table, one per classified filtering provider, plus the community DoH-IP blocklists noted as the path to a future DoH-aware check | `docs/dns-providers.md` |
| [dnsprivacy.org public resolvers](https://dnsprivacy.org/public_resolvers/) | public docs, linked not copied | Corroboration of the SEC-14 table's Quad9/Cloudflare/Google/DNS4EU/CleanBrowsing/AdGuard/ControlD entries; its only addition, Wikimedia DNS, is DoH/DoT-only and privacy-focused with no malware filtering, so it stayed out of scope | `docs/dns-providers.md` |
| [diataxis-docs-framework](https://github.com/anivar/developer-docs-framework) (Anivar Aravind) | MIT | A user-level Vibe skill (`~/.vibe/skills/diataxis-docs-framework/`, installed, not vendored): Diataxis page types, 27 documentation rules and six style guides. It shapes how this repo's docs are written and reviewed; no part of it is committed here | `~/.vibe/skills/` (machine-level), this file |
| [AppleDB](https://appledb.dev) | public data, MIT-licensed project | The per-model device page the report links (`https://appledb.dev/device/<model>.html?filter=release`): specifications and the software Apple still offers that model. Linked, never scraped — no data is ingested | `bin/status-report.sh` (basis table), report JSON `machine.device_url` |
| [CISA KEV](https://www.cisa.gov/known-exploited-vulnerabilities-catalog) | public data | Known-exploited-vulnerabilities catalogue for the VUL watch | `docs/daily-agent.md` §8 (VUL-02) |
| [NVD](https://nvd.nist.gov) | public data | Vulnerability references linked from check rows | spec §5 Links column |
| [launchd.info](https://www.launchd.info), [ss64.com](https://ss64.com/mac) | public docs | Command references used as how-to/source links in the spec | `docs/daily-agent.md` §5 Links column |
| Apple Support / Apple Developer documentation | proprietary docs, linked not copied | Per-check how-to/source links (FileVault, SIP, Gatekeeper, firewall, Time Machine, XProtect…) | `docs/daily-agent.md` §5 Links column |
| [Homebrew](https://brew.sh) documentation | BSD-2 | brew command references (outdated, doctor, taps, services, attestations) | UPD/HLT/CFG rows and links |

If you believe something here is missing or mis-attributed, open an issue —
this file is part of the public contract.
