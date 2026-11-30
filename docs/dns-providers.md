# DNS providers

The resolver table behind `SEC-14`. The check classifies every
`scutil --dns` nameserver against these addresses; this page is the
human-readable half of that table, with the source that vouches for each
entry. The addresses live in `dns-providers.yaml` — the one file contributors
edit; `bin/dns-classify.py` reads it, and test T-53 fails if this page and
the YAML list different resolvers.

The **IPv4/IPv6 and DoH endpoint columns are the addresses to configure for
protection** — the IPs in Network settings or on the router, the endpoint in a
browser, router or encrypted-DNS profile. An entry with `—` in the DoH column
means the endpoint was not verified, not that none exists.

All entries were verified on 2026-11-29 against the
[AdGuard DNS providers KB](https://adguard-dns.io/kb/general/dns-providers/),
the [curl DNS-over-HTTPS wiki](https://github.com/curl/curl/wiki/DNS-over-HTTPS),
[dnsprivacy.org's public resolvers](https://dnsprivacy.org/public_resolvers/)
(which corroborates the Quad9/Cloudflare/Google/DNS4EU/CleanBrowsing/AdGuard/
ControlD entries and adds only Wikimedia DNS — DoH/DoT-only, privacy-focused,
no malware filtering, out of scope) and each provider's own documentation.
Refresh both halves when either changes materially — and only with
malware/phishing filtering in scope.

## Filtering resolvers — SEC-14 `pass`

| Provider | Variant | IPv4 | IPv6 | DoH endpoint | Blocks | Source |
|---|---|---|---|---|---|---|
| Quad9 | Threat blocking | `9.9.9.9`, `149.112.112.112` | `2620:fe::fe`, `2620:fe::9` | [dns.quad9.net/dns-query](https://dns.quad9.net/dns-query) | malware, phishing | [quad9.net](https://quad9.net) |
| Quad9 | Ad-block | `9.9.9.11`, `149.112.112.11` | `2620:fe::11` | [dns11.quad9.net/dns-query](https://dns11.quad9.net/dns-query) | malware, phishing, ads | [quad9.net](https://quad9.net) |
| Cloudflare | Security | `1.1.1.2`, `1.0.0.2` | `2606:4700:4700::1112`, `2606:4700:4700::1002` | [security.cloudflare-dns.com/dns-query](https://security.cloudflare-dns.com/dns-query) | malware | [developers.cloudflare.com](https://developers.cloudflare.com/1.1.1.1/setup/) |
| Cloudflare | Family | `1.1.1.3`, `1.0.0.3` | `2606:4700:4700::1113`, `2606:4700:4700::1003` | [family.cloudflare-dns.com/dns-query](https://family.cloudflare-dns.com/dns-query) | malware, adult | [developers.cloudflare.com](https://developers.cloudflare.com/1.1.1.1/setup/) |
| CleanBrowsing | Security | `185.228.168.9`, `185.228.169.9` | `2a0d:2a00:1::2`, `2a0d:2a00:2::2` | [doh.cleanbrowsing.org/doh/security-filter](https://doh.cleanbrowsing.org/doh/security-filter/) | phishing, malicious, spam | [cleanbrowsing.org](https://cleanbrowsing.org) |
| CleanBrowsing | Adult | `185.228.168.10`, `185.228.169.11` | `2a0d:2a00:1::1`, `2a0d:2a00:2::1` | [doh.cleanbrowsing.org/doh/adult-filter](https://doh.cleanbrowsing.org/doh/adult-filter/) | adult, malicious, phishing | [cleanbrowsing.org](https://cleanbrowsing.org) |
| AdGuard DNS | Default | `94.140.14.14`, `94.140.15.15` | `2a10:50c0::ad1:ff`, `2a10:50c0::ad2:ff` | [dns.adguard-dns.com/dns-query](https://dns.adguard-dns.com/dns-query) | ads, trackers, phishing | [adguard-dns.io](https://adguard-dns.io/kb/general/dns-providers/) |
| AdGuard DNS | Family | `94.140.14.15`, `94.140.15.16` | `2a10:50c0::bad1:ff`, `2a10:50c0::bad2:ff` | [family.adguard-dns.com/dns-query](https://family.adguard-dns.com/dns-query) | default + adult | [adguard-dns.io](https://adguard-dns.io/kb/general/dns-providers/) |
| OpenDNS | Standard | `208.67.222.222`, `208.67.220.220` | `2620:119:35::35`, `2620:119:53::53` | [doh.opendns.com/dns-query](https://doh.opendns.com/dns-query) | malware | [opendns.com](https://www.opendns.com) |
| OpenDNS | FamilyShield | `208.67.222.123`, `208.67.220.123` | — | [doh.familyshield.opendns.com/dns-query](https://doh.familyshield.opendns.com/dns-query) | adult, malware | [opendns.com](https://www.opendns.com) |
| Comodo Secure | — | `8.26.56.26`, `8.20.247.20` | — | — | phishing, spyware | [AdGuard KB](https://adguard-dns.io/kb/general/dns-providers/) |
| ControlD | Block malware (p1–p3) | `76.76.2.1`, `76.76.2.2`, `76.76.2.3` | — | [freedns.controld.com/p1](https://freedns.controld.com/p1) | malware (+ads, social on p2/p3) | [controld.com](https://controld.com) |
| NextDNS | Anycast | `45.90.28.0/22` — per-profile `45.90.28.x` / `45.90.30.x` | — | [dns.nextdns.io](https://dns.nextdns.io) — per-config `https://dns.nextdns.io/<id>` | configurable, malware/phishing included | [help.nextdns.io](https://help.nextdns.io/t/q6hp4j6/dns-nextdns-io-ip-addresses) |
| 360 Secure DNS | — | `101.226.4.6`, `218.30.118.6`, `123.125.81.6`, `140.207.198.6` | — | — | threat protection | [AdGuard KB](https://adguard-dns.io/kb/general/dns-providers/) |
| Ali DNS | AliGuard | `223.5.5.5`, `223.6.6.6` | `2400:3200::1`, `2400:3200:baba::1` | [dns.alidns.com/dns-query](https://dns.alidns.com/dns-query) | threats | [AdGuard KB](https://adguard-dns.io/kb/general/dns-providers/) |
| dns0.eu | Default tier | `193.110.81.0`, `185.253.5.0` | — | — | malware, phishing, C&C | [dns0.eu](https://dns0.eu) |
| DNS4EU | Protective | `86.54.11.1`, `86.54.11.201` | — | [protective.joindns4.eu/dns-query](https://protective.joindns4.eu/dns-query) | malware, phishing, C&C | [joindns4.eu](https://joindns4.eu) |
| Yandex | Safe | `77.88.8.88`, `77.88.8.2` | `2a02:6b8::feed:bad`, `2a02:6b8:0:1::feed:bad` | — | infected, fraudulent sites | [dns.yandex.com](https://dns.yandex.com) |

## Known non-filtering resolvers — SEC-14 `warn`

These are listed for identification — a report naming one of these addresses
means the machine resolves through a resolver that does not filter.

| Provider | Variant | IPv4 | IPv6 | Source |
|---|---|---|---|---|
| Google Public DNS | — | `8.8.8.8`, `8.8.4.4` | `2001:4860:4860::8888`, `2001:4860:4860::8844` | [dns.google](https://dns.google) |
| Cloudflare | Standard | `1.1.1.1`, `1.0.0.1` | `2606:4700:4700::1111`, `2606:4700:4700::1001` | [developers.cloudflare.com](https://developers.cloudflare.com/1.1.1.1/setup/) |
| Quad9 | Unfiltered | `9.9.9.10`, `149.112.112.10` | `2620:fe::10` | [quad9.net](https://quad9.net) |
| AdGuard DNS | Unfiltered | `94.140.14.140`, `94.140.14.141` | `2a10:50c0::1:ff`, `2a10:50c0::2:ff` | [adguard-dns.io](https://adguard-dns.io/kb/general/dns-providers/) |
| OpenDNS | Sandbox | `208.67.222.2`, `208.67.220.2` | `2620:0:ccc::2`, `2620:0:ccd::2` | [opendns.com](https://www.opendns.com) |
| ControlD | Non-filtering (p0) | `76.76.2.0`, `76.76.10.0` | `2606:1a40::`, `2606:1a40:1::` | [controld.com](https://controld.com) |
| Yandex | Basic | `77.88.8.8`, `77.88.8.1` | `2a02:6b8::feed:0ff`, `2a02:6b8:0:1::feed:0ff` | [dns.yandex.com](https://dns.yandex.com) |

## If your resolver is not on this list

SEC-14 says `info` and names the resolver when it classifies nothing — that
is the honest answer, not a pass. This list is curatorial, not
authoritative: providers change addresses, and no list can prove what a
router or a DoH profile forwards to. To verify a resolver yourself:

1. Look it up in the reference directories — the
   [AdGuard DNS providers KB](https://adguard-dns.io/kb/general/dns-providers/),
   the [curl DNS-over-HTTPS wiki](https://github.com/curl/curl/wiki/DNS-over-HTTPS)
   and [dnsprivacy.org's public resolvers](https://dnsprivacy.org/public_resolvers/)
   state what each service filters and how it is reached.
2. Ask whoever runs it — ISP, employer, hotel — whether it blocks malware and
   phishing domains, and remember the upstream can differ from what the
   machine sees.
3. Or switch to a known filtering address from the table above — two IPs in
   Network settings or on the router is the whole change.

If a resolver turns out to filter malware/phishing reliably, propose adding
it: an entry needs plain port-53 addresses, a statement of what it blocks
and a source link. `dns-providers.yaml` and this page then grow together,
and T-53 keeps them in sync.

## What the check cannot verify

- **Local proxy** — `127.0.0.1` and `::1` count as `pass`: the proxy (the
  NextDNS app, dnscrypt-proxy) filters by its own local configuration, which
  `scutil --dns` cannot see through.
- **DoH endpoints** — `scutil --dns` never shows an encrypted endpoint, so a
  machine that filters via the DoH column above still reads from its plain
  resolvers. A DoH-aware extension would have to read the installed
  encrypted-DNS profile, not the resolver list; the curl wiki links two
  community inventories of DoH endpoints and their addresses
  ([hagezi's bypass list](https://github.com/hagezi/dns-blocklists#bypass),
  [dibdot's DoH-IP-blocklists](https://github.com/dibdot/DoH-IP-blocklists))
  that could classify what such a profile points at.
- **Private or unrecognized resolvers** — RFC 1918, link-local and IPv6 ULA
  addresses, and unrecognized public IPs, read `info`: the machine cannot see
  what a router forwards, and a DoH profile hides its upstream entirely.
- **No plain port-53 addresses** — BebasDNS, DeCloudUs, Mullvad and the
  DoT-only privacy resolvers serve no plain DNS, so they can never appear as
  a macOS nameserver; they are deliberately absent from the table.
- **Not yet in the table** — CERT Estonia
  ([dns.cert.ee/dns-query](https://dns.cert.ee/dns-query)) and CIRA Canadian
  Shield Protected
  ([protected.canadianshield.cira.ca/dns-query](https://protected.canadianshield.cira.ca/dns-query))
  block phishing and malware but offer DoH/DoT endpoints whose plain-DNS
  addresses were not verified; they stay unclassified until they are. The
  small community resolvers on the curl wiki (arnor.org, DNSDOH, Tiarap,
  dnslow.me and similar) were considered and rejected: they filter, but the
  wiki itself warns that its entries end up on blocklists — endpoints that
  churn are a poor foundation for a deterministic check.
- **Not verified, left unclassified** (`info`): DNS.SB, DNS.Watch.
