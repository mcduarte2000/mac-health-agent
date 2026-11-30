#!/usr/bin/env python3
"""dns-classify.py — classify DNS resolver IPs against dns-providers.yaml.

Reads one IP per line on stdin and prints one "<ip> <class>" line per IP:
local | filter | nonfilter | private | unknown. SEC-14 (bin/daily-check.sh)
maps local/filter to pass, nonfilter to warn, private/unknown to info.

The YAML parser is deliberately strict — it accepts exactly the shape
dns-providers.yaml uses and fails loudly (exit 1) on anything else, so a
broken contributor edit turns the check `unverified` instead of silently
misclassifying. The repo has no PyYAML dependency; this is not a general
YAML parser. load_table() and classify() are importable: test T-53 uses them
to keep the YAML and docs/dns-providers.md in sync.
"""

import ipaddress
import re
import sys

SECTIONS = ("filtering", "nonfiltering", "local")
KEYS = ("provider", "variant", "ipv4", "ipv6", "anycast4",
        "blocks", "doh", "source")

ENTRY_RE = re.compile(r"  - ([a-z0-9]+): (.*)$")
KEY_RE = re.compile(r"    ([a-z0-9]+): ?(.*)$")
ITEM_RE = re.compile(r"      - (.*)$")
SECTION_RE = re.compile(r"([a-z]+):$")


def _val(s):
    s = s.strip()
    if len(s) >= 2 and s[0] == '"' and s[-1] == '"':
        s = s[1:-1]
    return s


def load_table(path):
    """Parse the strict YAML subset used by dns-providers.yaml.

    Returns {section: [entry, ...]}. Exits non-zero on any line that does
    not match the documented shape, on an unknown section or key, or on an
    entry without an address — never returns a half-parsed table.
    """
    entries = dict((s, []) for s in SECTIONS)
    section = None
    entry = None
    key = None

    def fail(n, line):
        sys.exit("dns-classify: %s:%d: cannot parse: %r" % (path, n, line))

    with open(path, encoding="utf-8") as fh:
        for n, raw in enumerate(fh, 1):
            line = raw.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            if not line.startswith(" "):
                m = SECTION_RE.match(line)
                if not m or m.group(1) not in SECTIONS:
                    fail(n, line)
                section, entry, key = m.group(1), None, None
            elif ENTRY_RE.match(line):
                m = ENTRY_RE.match(line)
                if section is None or m.group(1) not in KEYS:
                    fail(n, line)
                entry, key = {}, m.group(1)
                entry[key] = _val(m.group(2))
                entries[section].append(entry)
            elif KEY_RE.match(line):
                m = KEY_RE.match(line)
                if entry is None or m.group(1) not in KEYS:
                    fail(n, line)
                key = m.group(1)
                entry[key] = _val(m.group(2)) if m.group(2) else []
            elif ITEM_RE.match(line):
                if entry is None or key is None:
                    fail(n, line)
                if not isinstance(entry.get(key), list):
                    entry[key] = []
                entry[key].append(_val(ITEM_RE.match(line).group(1)))
            else:
                fail(n, line)

    for section in SECTIONS:
        for entry in entries[section]:
            if "provider" not in entry:
                sys.exit("dns-classify: %s: entry without provider in %s"
                         % (path, section))
            if not any(k in entry for k in ("ipv4", "ipv6", "anycast4")):
                sys.exit("dns-classify: %s: %s has no ipv4/ipv6/anycast4"
                         % (path, entry.get("provider", "?")))
            if "anycast4" in entry:
                try:
                    ipaddress.ip_network(entry["anycast4"])
                except ValueError:
                    sys.exit("dns-classify: %s: bad anycast4: %s"
                             % (path, entry["anycast4"]))
    return entries


def classify(ips, table):
    """Yield (ip, class) pairs. Exact matches first, anycast4 nets second,
    private ranges third, unknown last — never a guess beyond the table."""
    exact = {}
    nets = []
    for cls, sec in (("local", "local"), ("filter", "filtering"),
                     ("nonfilter", "nonfiltering")):
        for entry in table[sec]:
            for k in ("ipv4", "ipv6"):
                for ip in entry.get(k, []):
                    exact[ip] = cls
            if "anycast4" in entry:
                nets.append((ipaddress.ip_network(entry["anycast4"]), cls))

    out = []
    for ip in ips:
        ip = ip.strip()
        if not ip:
            continue
        if ip in exact:
            out.append((ip, exact[ip]))
            continue
        cls = "unknown"
        try:
            addr = ipaddress.ip_address(ip)
            if addr.is_private or addr.is_link_local:
                cls = "private"
            for net, ncls in nets:
                if addr.version == net.version and addr in net:
                    cls = ncls
        except ValueError:
            pass  # not an address the table can know — unknown, not a crash
        out.append((ip, cls))
    return out


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: dns-classify.py <dns-providers.yaml>  "
                 "# one IP per line on stdin")
    table = load_table(sys.argv[1])
    for ip, cls in classify(sys.stdin, table):
        print("%s %s" % (ip, cls))


if __name__ == "__main__":
    main()
