#!/bin/bash
# daily-check.sh — deterministic, read-only health checks for this Mac.
#
# Stage 1 of the daily agent: runs without sudo, without an LLM, and without network
# access except where a check explicitly needs it (softwareupdate, curl localhost).
# Writes a machine-readable JSON report and a human log; the AI agent (stage 2) reads
# the JSON, interprets it, researches vulnerabilities, and notifies.
#
# Contract: see docs/daily-agent.md §0. Exit codes: 0 all pass, 1 warnings,
# 2 failures (P0-class), 3 the script itself could not complete.
#
# Usage: bin/daily-check.sh [--quiet]

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
source "$ROOT/bin/lib-config.sh"
SKIP_CHECKS=$(cfg '.checks.skip | join(",")' '')
REPORTS="$ROOT/reports"
LOGS="$ROOT/logs"
STATE="$ROOT/state"
mkdir -p "$REPORTS" "$LOGS" "$STATE" || exit 3

STAMP="$(date +%Y-%m-%d-%H%M)"
TODAY="$(date +%Y-%m-%d)"
TMP="$(mktemp -t dailycheck)" || exit 3
DOCTOR_TXT=""
trap 'rm -f "$TMP" ${DOCTOR_TXT:+"$DOCTOR_TXT"}' EXIT

started=$(date +%s)
QUIET=0
[ "${1:-}" = "--quiet" ] && QUIET=1

# ---------------------------------------------------------------- helpers
# emit <id> <status> <value> <expected> <detail>
emit() {
  local id="$1" status="$2" value="${3:-}" expected="${4:-}" detail="${5:-}"
  # checks.skip from config.json: a skipped ID emits no row at all
  case ",${SKIP_CHECKS}," in *",$id,"*) return 0 ;; esac
  # TSV is the wire format; strip tabs/newlines so the record cannot break.
  value=$(printf '%s' "$value" | tr '\t\n' '  ' | cut -c1-400)
  expected=$(printf '%s' "$expected" | tr '\t\n' '  ' | cut -c1-200)
  detail=$(printf '%s' "$detail" | tr '\t\n' '  ' | cut -c1-500)
  printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$status" "$value" "$expected" "$detail" >>"$TMP"
}

# have <command> — true if the binary exists
have() { command -v "$1" >/dev/null 2>&1; }

# unverified <id> <reason> <command-the-user-can-run>
unverified() { emit "$1" "unverified" "unknown" "n/a" "$2 — user: $3"; }

# ---------------------------------------------------------------- SEC
if have fdesetup; then
  if fdesetup status 2>/dev/null | grep -q "FileVault is On"; then
    emit SEC-01 pass "on" "on" "fdesetup status"
  else
    emit SEC-01 fail "off" "on" "FileVault must be on: sudo fdesetup enable"
  fi
else
  unverified SEC-01 "fdesetup missing" "fdesetup status"
fi

sip_status=$(csrutil status 2>/dev/null)
if printf '%s' "$sip_status" | grep -q "enabled" && ! printf '%s' "$sip_status" | grep -qi "custom configuration\|unknown"; then
  emit SEC-02 pass "enabled" "enabled" "csrutil status"
else
  emit SEC-02 fail "$sip_status" "enabled" "SIP must stay fully enabled"
fi

if spctl --status 2>/dev/null | grep -q "assessments enabled"; then
  emit SEC-03 pass "enabled" "enabled" "spctl --status"
else
  emit SEC-03 warn "disabled" "enabled" "spctl --status"
fi

FW=/usr/libexec/ApplicationFirewall/socketfilterfw
if [ -x "$FW" ]; then
  if "$FW" --getglobalstate 2>/dev/null | grep -qi "enabled"; then
    emit SEC-04 pass "enabled" "enabled" "$FW --getglobalstate"
  else
    emit SEC-04 fail "disabled" "enabled" "sudo $FW --setglobalstate on"
  fi
  # "Stealth mode is on" (this macOS) — "enabled" is only what --getglobalstate prints
  if "$FW" --getstealthmode 2>/dev/null | grep -qiE "enabled|mode is on"; then
    emit SEC-05 pass "enabled" "enabled" "stealth mode on"
  else
    emit SEC-05 warn "disabled" "enabled" "sudo $FW --setstealthmode on"
  fi
  # Orphaned path rules. Traps documented in docs/daily-agent.md §5.1:
  # trailing space per line, %20 encoding, ephemeral paths, and identifier-keyed
  # rules macOS cannot remove (accepted per-path, not per-check, so new orphans
  # still warn). NB: bash 3.2 (macOS) cannot parse `case` inside $( ... ) — use [[ ]].
  ACC="$STATE/firewall-orphan-acceptances.txt"
  orphans=$("$FW" --listapps 2>/dev/null | grep -E "^[0-9]+ : " \
    | sed 's/^[0-9]* : //; s/[[:space:]]*$//' \
    | while IFS= read -r p; do
        [ -z "$p" ] && continue
        [[ "$p" == /* ]] || continue
        dec=$(printf '%s' "$p" | sed 's/%20/ /g')
        [[ "$dec" == /private/var/folders/* ]] && continue
        [[ "$dec" == /Library/SystemExtensions/* ]] && continue
        { [ -s "$ACC" ] && grep -qxF -- "$dec" "$ACC"; } && continue
        [ -e "$dec" ] || echo "$dec"
      done)
  n_orphans=$(printf '%s' "$orphans" | grep -c . || true)
  n_acc=0
  [ -s "$ACC" ] && n_acc=$(grep -cvE '^[[:space:]]*#|^[[:space:]]*$' "$ACC" || true)
  if [ "$n_orphans" -eq 0 ]; then
    emit SEC-06 pass "0 ($n_acc accepted)" "0" \
      "no orphaned firewall path rules; $n_acc accepted in state/firewall-orphan-acceptances.txt (unremovable by macOS)"
  else
    emit SEC-06 warn "$n_orphans" "0" "orphaned: $(printf '%s' "$orphans" | tr '\n' ';')"
  fi
else
  unverified SEC-06 "$FW missing" "ls /usr/libexec/ApplicationFirewall"
fi

guest=$(defaults read /Library/Preferences/com.apple.loginwindow GuestEnabled 2>/dev/null || echo "0")
if [ "$guest" = "0" ]; then
  emit SEC-07 pass "0" "0" "guest account disabled"
else
  emit SEC-07 warn "1" "0" "guest account enabled"
fi

if defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser >/dev/null 2>&1; then
  emit SEC-08 fail "$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null)" "absent" "autologin is set"
else
  emit SEC-08 pass "absent" "absent" "no autologin"
fi

# Listening sockets: report anything not bound to loopback for the agent to judge.
listeners=$(lsof -nP -iTCP -sTCP:LISTEN 2>/dev/null | awk 'NR>1{print $1" "$9}' | sort -u)
wide=$(printf '%s\n' "$listeners" | grep -cE '(\*|0\.0\.0\.0|\[::\]):' || true)
# `0.0.0.0:[` used to be in this pattern and can never match: lsof -nP prints
# "*:port" for both IPv4 and IPv6 wildcards.
emit SEC-09 info "$wide non-loopback" "review" "$(printf '%s' "$listeners" | tr '\n' ';')"

if pgrep -fl vncserver >/dev/null 2>&1; then
  emit SEC-10 warn "running" "stopped" "RealVNC server is running"
else
  emit SEC-10 pass "stopped" "stopped" "no VNC server process"
fi

# SEC-11/SEC-12 need root, so the user confirms out-of-band and the answer is
# recorded (dated, per check ID) in state/user-confirmations.txt. bash 3.2: no
# `case` inside $( ) — use grep -q.
CONF="$STATE/user-confirmations.txt"
confirm_date() { # $1 = check id -> latest confirmation date or empty
  [ -s "$CONF" ] || return 0
  grep -vE '^[[:space:]]*#|^[[:space:]]*$' "$CONF" | grep -E "[[:space:]]$1[[:space:]]" \
    | tail -1 | awk '{print $1}'
}
c11=$(confirm_date SEC-11)
if [ -n "$c11" ]; then
  emit SEC-11 pass "true" "n/a" "user-confirmed $c11 in state/user-confirmations.txt"
else
  unverified SEC-11 "needs root" "sudo fdesetup haspersonalrecoverykey"
fi
c12=$(confirm_date SEC-12)
if [ -n "$c12" ]; then
  emit SEC-12 pass "ENABLED" "n/a" "user-confirmed $c12 in state/user-confirmations.txt"
else
  unverified SEC-12 "needs root" "sudo sysadminctl -secureTokenStatus \$USER"
fi

# SEC-13: distrusted roots in the system bundle (macOS-owned; only an OS update fixes it)
if [ -r /etc/ssl/cert.pem ] && have openssl; then
  bad_ca=$(openssl crl2pkcs7 -nocrl -certfile /etc/ssl/cert.pem 2>/dev/null \
    | openssl pkcs7 -print_certs -noout 2>/dev/null \
    | grep -Eci "^subject=.*(AAA Certificate Services|emSign ECC Root CA - G3)" || true)
  if [ "$bad_ca" -eq 0 ]; then
    emit SEC-13 pass "0" "0" "no distrusted roots in /etc/ssl/cert.pem"
  else
    emit SEC-13 warn "$bad_ca" "0" "distrusted roots present; brew bundle at /opt/homebrew/etc/ca-certificates/cert.pem is the clean one"
  fi
else
  unverified SEC-13 "cannot read bundle" "openssl crl2pkcs7 -nocrl -certfile /etc/ssl/cert.pem"
fi

# SEC-14 start
# DNS resolvers classified against a curated table (verified 2026-11-29; the
# spec §5 row records the verdicts, the IPs live here). MYMAC_SCUTIL_DNS points
# at a fixture file so tests classify offline (same seam pattern as
# MYMAC_SOFA_URL).
dns_src=$(scutil --dns 2>/dev/null)
if [ -n "${MYMAC_SCUTIL_DNS:-}" ] && [ -f "${MYMAC_SCUTIL_DNS}" ]; then
  dns_src=$(cat "$MYMAC_SCUTIL_DNS")
fi
dns_ips=$(printf '%s\n' "$dns_src" | sed -n 's/^ *nameserver\[[0-9][0-9]*\] : //p' | sort -u | tr '\n' ' ')

# dns_class <ip> — filter | nonfilter | local | private | unknown
# Curated from the AdGuard DNS providers knowledge base
# (https://adguard-dns.io/kb/general/dns-providers/) plus each provider's own
# docs; every entry below blocks malware/phishing (or is explicitly
# non-filtering). Providers with no plain port-53 addresses (BebasDNS,
# DeCloudUs, Mullvad, the DoT-only privacy resolvers) cannot appear in
# scutil --dns and are deliberately absent. Verified 2026-11-29.
dns_class() {
  case "$1" in
    127.0.0.1|::1) echo local ;;
    # Quad9 threat blocking (+ its ad-block variant 9.9.9.11)
    9.9.9.9|149.112.112.112|2620:fe::fe|2620:fe::9) echo filter ;;
    9.9.9.11|149.112.112.11|2620:fe::11) echo filter ;;
    # Cloudflare Security (malware) and Family (malware + adult)
    1.1.1.2|1.0.0.2|2606:4700:4700::1112|2606:4700:4700::1002) echo filter ;;
    1.1.1.3|1.0.0.3|2606:4700:4700::1113|2606:4700:4700::1003) echo filter ;;
    # CleanBrowsing Security and Adult filters (both block malicious + phishing)
    185.228.168.9|185.228.169.9|2a0d:2a00:1::2|2a0d:2a00:2::2) echo filter ;;
    185.228.168.10|185.228.169.11|2a0d:2a00:1::1|2a0d:2a00:2::1) echo filter ;;
    # AdGuard DNS Default (ads/trackers/phishing) and Family
    94.140.14.14|94.140.15.15|2a10:50c0::ad1:ff|2a10:50c0::ad2:ff) echo filter ;;
    94.140.14.15|94.140.15.16|2a10:50c0::bad1:ff|2a10:50c0::bad2:ff) echo filter ;;
    # OpenDNS Standard (malware) and FamilyShield
    208.67.222.222|208.67.220.220|2620:119:35::35|2620:119:53::53) echo filter ;;
    208.67.222.123|208.67.220.123) echo filter ;;
    # Comodo Secure (phishing/spyware), 360 (threat protection), Ali/AliGuard
    8.26.56.26|8.20.247.20) echo filter ;;
    101.226.4.6|218.30.118.6|123.125.81.6|140.207.198.6) echo filter ;;
    223.5.5.5|223.6.6.6|2400:3200::1|2400:3200:baba::1) echo filter ;;
    # ControlD block-malware variants (p1/p2/p3)
    76.76.2.1|76.76.2.2|76.76.2.3) echo filter ;;
    # NextDNS anycast 45.90.28.0/22 (AS34939): per-profile 45.90.28.x / 45.90.30.x
    45.90.28.*|45.90.29.*|45.90.30.*|45.90.31.*) echo filter ;;
    # dns0.eu default tier, DNS4EU Protective, Yandex Safe
    193.110.81.0|185.253.5.0) echo filter ;;
    86.54.11.1|86.54.11.201) echo filter ;;
    77.88.8.88|77.88.8.2|2a02:6b8::feed:bad|2a02:6b8:0:1::feed:bad) echo filter ;;
    # Known non-filtering: Google, plain Cloudflare, Quad9 unfiltered, AdGuard
    # unfiltered, OpenDNS Sandbox, ControlD non-filtering, Yandex Basic
    8.8.8.8|8.8.4.4|2001:4860:4860::8888|2001:4860:4860::8844) echo nonfilter ;;
    1.1.1.1|1.0.0.1|2606:4700:4700::1111|2606:4700:4700::1001) echo nonfilter ;;
    9.9.9.10|149.112.112.10|2620:fe::10) echo nonfilter ;;
    94.140.14.140|94.140.14.141|2a10:50c0::1:ff|2a10:50c0::2:ff) echo nonfilter ;;
    208.67.222.2|208.67.220.2|2620:0:ccc::2|2620:0:ccd::2) echo nonfilter ;;
    76.76.2.0|76.76.10.0|2606:1a40::|2606:1a40:1::) echo nonfilter ;;
    77.88.8.8|77.88.8.1|2a02:6b8::feed:0ff|2a02:6b8:0:1::feed:0ff) echo nonfilter ;;
    # Router/LAN resolvers: the machine cannot see what they forward
    10.*|192.168.*|172.1[6-9].*|172.2[0-9].*|172.3[0-1].*|169.254.*|fe80:*|fd[0-9a-f]*:*) echo private ;;
    *) echo unknown ;;
  esac
}

if [ -z "$dns_ips" ]; then
  unverified SEC-14 "scutil --dns shows no nameserver" "scutil --dns"
else
  dns_ok=""; dns_bad=""; dns_meh=""
  for ip in $dns_ips; do
    case "$(dns_class "$ip")" in
      local|filter) dns_ok="$dns_ok $ip" ;;
      nonfilter)    dns_bad="$dns_bad $ip" ;;
      *)            dns_meh="$dns_meh $ip" ;;
    esac
  done
  if [ -n "$dns_bad" ]; then
    emit SEC-14 warn "$dns_ips" "filtering resolvers" "non-filtering resolver(s):$dns_bad — point DNS at Quad9, Cloudflare 1.1.1.2, CleanBrowsing Security, AdGuard DNS, OpenDNS FamilyShield or NextDNS"
  elif [ -z "$dns_meh" ]; then
    emit SEC-14 pass "$dns_ips" "filtering resolvers" "every resolver filters malware/phishing:$dns_ok"
  elif [ -n "$dns_ok" ]; then
    emit SEC-14 info "$dns_ips" "filtering resolvers" "filtering:$dns_ok — but not on the known-providers list:$dns_meh (a router or a DoH profile can hide its upstream; see docs/dns-providers.md)"
  else
    emit SEC-14 info "$dns_ips" "filtering resolvers" "resolvers not on the known-providers list:$dns_meh — verify they filter malware/phishing (docs/dns-providers.md · https://adguard-dns.io/kb/general/dns-providers/); a router or a DoH profile hides its upstream from scutil"
  fi
fi
# SEC-14 end

bad_keys=""
for f in "$HOME"/.ssh/*; do
  [ -f "$f" ] || continue
  case "$(head -1 "$f" 2>/dev/null)" in
    *"PRIVATE KEY"*)
      p=$(stat -f %Lp "$f" 2>/dev/null)
      [ "$p" = "600" ] || bad_keys="$bad_keys$(basename "$f"):$p "
      ;;
  esac
done
bad_cred=""
for f in "$HOME/.netrc" "$HOME/.git-credentials" "$HOME/.docker/config.json" \
         "$HOME/.kube/config" "$HOME/.config/gh/hosts.yml" "$HOME/.aws/credentials"; do
  if [ -e "$f" ]; then
    m=$(stat -f '%Lp' "$f" 2>/dev/null)
    case "$m" in 600|400) : ;; *) bad_cred="$bad_cred$(basename "$f"):$m " ;; esac
  fi
done
if [ -z "$bad_keys" ] && [ -z "$bad_cred" ]; then
  emit SEC-15 pass "ok" "600" "ssh keys and credential files are 600/400"
elif [ -n "$bad_cred" ]; then
  emit SEC-15 warn "$bad_keys$bad_cred" "600" "chmod 600 the listed keys and credential files (modes only — contents never read)"
else
  emit SEC-15 warn "$bad_keys" "600" "chmod 600 the listed keys"
fi

# SEC-16 — apps in /Applications carrying the quarantine flag. The *diff* against the
# baseline belongs to stage 2/state; stage 1 measures the count and the newest app.
q_count=0
q_apps=""
for app in /Applications/*.app; do
  [ -e "$app" ] || continue
  if xattr -l "$app" 2>/dev/null | grep -q 'com.apple.quarantine'; then
    q_count=$((q_count + 1))
    q_apps="$q_apps $(basename "$app")"
  fi
done
newest_app=$(find /Applications -maxdepth 1 -name '*.app' -exec stat -f '%m %N' {} \; 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)
emit SEC-16 info "$q_count quarantined; newest: ${newest_app:-none}" "baseline" "quarantine-flagged apps in /Applications:${q_apps:- none}"


# ---- SEC-17..31: platform hardening and exposure checks borrowed from macAssay's
# ---- CHECKS.md (docs/prior-art.md). All read-only, none need sudo or Full Disk Access;
# ---- each was verified unprivileged on this Mac before wiring in.

# SEC-17 screen lock
# note: sysadminctl prints the delay line to stderr on this macOS build
sl_all=$(sysadminctl -screenLock status 2>&1)
sl=$(printf '%s' "$sl_all" | sed -n 's/.*delay is \([0-9]*\) seconds.*/\1/p')
if [ -n "$sl" ]; then
  if [ "$sl" -gt 300 ]; then
    emit SEC-17 warn "${sl}s" "<=300" "screen lock delay ${sl}s"
  else
    emit SEC-17 pass "${sl}s" "<=300" "screen lock delay ${sl}s"
  fi
elif printf '%s' "$sl_all" | grep -qi "off"; then
  emit SEC-17 fail "off" "<=300" "screen lock disabled — user: sysadminctl -screenLock enable"
else
  unverified SEC-17 "screenLock status unreadable" "sysadminctl -screenLock status"
fi

# SEC-18 boot-args
ba=$(nvram boot-args 2>/dev/null | sed -n 's/^[[:space:]]*boot-args[[:space:]]*//p')
if [ -z "$ba" ]; then
  emit SEC-18 pass "none" "none" "no boot-args set"
else
  case "$ba" in
    *csr-active-config*|*kext-dev-mode=1*|*amfi*=0*|*"-v"*|*dart=0*)
      emit SEC-18 fail "$ba" "none" "dangerous boot-args — user: sudo nvram boot-args=\"\"" ;;
    *)
      emit SEC-18 warn "$ba" "none" "non-standard boot-args present" ;;
  esac
fi

# SEC-19 download quarantine (absent key means the default: on)
lq=$(defaults read com.apple.LaunchServices LSQuarantine 2>/dev/null)
if [ "$lq" = "0" ]; then
  emit SEC-19 fail "off" "on" "LSQuarantine disabled — user: sudo defaults write com.apple.LaunchServices LSQuarantine -bool true"
else
  emit SEC-19 pass "${lq:-absent=default on}" "on" "download quarantine on"
fi

# SEC-20 library validation
lv=$(defaults read /Library/Preferences/com.apple.security.libraryvalidation DisableLibraryValidation 2>/dev/null)
if [ "$lv" = "1" ]; then
  emit SEC-20 fail "disabled" "enabled" "library validation off — user: sudo defaults delete /Library/Preferences/com.apple.security.libraryvalidation DisableLibraryValidation"
else
  emit SEC-20 pass "enabled" "enabled" "library validation on"
fi

# SEC-21 signed system volume (authenticated root)
ar=$(csrutil authenticated-root status 2>/dev/null | awk '{print tolower($NF)}')
if [ "$ar" = "enabled" ]; then
  emit SEC-21 pass "enabled" "enabled" "authenticated root (SSV) on"
else
  emit SEC-21 fail "${ar:-unknown}" "enabled" "authenticated root off"
fi

# SEC-22 world-writable apps
ww=$(find /Applications -maxdepth 2 -name '*.app' -perm -2 2>/dev/null | head -5 | tr '\n' ';')
n_ww=$(printf '%s' "$ww" | grep -c . || true)
if [ "$n_ww" -gt 0 ]; then
  emit SEC-22 warn "$n_ww" "0" "world-writable apps: $ww — user: sudo chmod -R go-w on them"
else
  emit SEC-22 pass "0" "0" "no world-writable .app under /Applications"
fi

# SEC-23 DYLD_INSERT_LIBRARIES in the launchd environment
dy=$(launchctl getenv DYLD_INSERT_LIBRARIES 2>/dev/null)
if [ -n "$dy" ]; then
  emit SEC-23 fail "set" "unset" "DYLD_INSERT_LIBRARIES=$dy — user: sudo launchctl unsetenv DYLD_INSERT_LIBRARIES"
else
  emit SEC-23 pass "unset" "unset" "no DYLD_INSERT_LIBRARIES in launchd env"
fi

# SEC-24 login hook
lh=$(defaults read /Library/Preferences/com.apple.loginwindow LoginHook 2>/dev/null)
# Explicit system path: `defaults read com.apple.loginwindow` reads the USER domain,
# where this key never lives — a real system-wide hook would have been invisible.
if [ -n "$lh" ]; then
  emit SEC-24 fail "$lh" "unset" "login hook set — user: sudo defaults delete /Library/Preferences/com.apple.loginwindow LoginHook"
else
  emit SEC-24 pass "unset" "unset" "no login hook"
fi

# SEC-25 non-default /etc/hosts entries
hosts_extra=$(awk '!/^[[:space:]]*(#|$)/ && !/^(127\.0\.0\.1|255\.255\.255\.255|::1)[[:space:]]/' /etc/hosts 2>/dev/null | grep -c . || true)
if [ "$hosts_extra" -gt 0 ]; then
  emit SEC-25 warn "$hosts_extra" "0" "non-default /etc/hosts entries — inspect: cat /etc/hosts"
else
  emit SEC-25 pass "0" "0" "/etc/hosts has only default entries"
fi

# SEC-26 system proxy
px=$(scutil --proxy 2>/dev/null | awk '/(HTTPEnable|HTTPSEnable|SOCKSEnable|ProxyAutoConfigEnable) *:/ {if ($NF==1) c++} END{print c+0}')
if [ "$px" -gt 0 ]; then
  emit SEC-26 warn "$px" "0" "a system proxy is enabled — scutil --proxy"
else
  emit SEC-26 pass "0" "0" "no system proxy"
fi

# SEC-27 user crontab
if crontab -l >/dev/null 2>&1; then
  n_cr=$(crontab -l 2>/dev/null | grep -vcE '^[[:space:]]*(#|$)' || true)
  if [ "${n_cr:-0}" -gt 0 ]; then
    emit SEC-27 warn "$n_cr" "0" "user crontab has $n_cr entries — crontab -l"
  else
    emit SEC-27 pass "no active entries" "none" "user crontab exists but has no non-comment entries"
  fi
else
  emit SEC-27 pass "none" "none" "no user crontab"
fi

# SEC-28 UID-0 accounts besides root
u0=$(dscl . -list /Users UniqueID 2>/dev/null | awk '$2==0 && $1!="root"{print $1}' | tr '\n' ' ')
if [ -n "$u0" ]; then
  emit SEC-28 fail "$u0" "only root" "UID-0 accounts besides root: $u0"
else
  emit SEC-28 pass "only root" "only root" "no UID-0 account besides root"
fi

# SEC-29 sudoers hygiene — names and modes only, contents are never read
sd=$(ls /etc/sudoers.d 2>/dev/null | grep -vE '^\.|~$' | tr '\n' ' ')
sm=$(stat -f '%Lp %u' /etc/sudoers 2>/dev/null)
if [ -n "$sd" ] || [ "$sm" != "440 0" ]; then
  emit SEC-29 warn "${sd:-none}; sudoers=$sm" "no extra files; 440 0" "unexpected sudoers.d entries or wrong mode — names only, never contents"
else
  emit SEC-29 pass "clean" "clean" "/etc/sudoers.d empty, /etc/sudoers is $sm"
fi

# SEC-30 tunnel tools running
tn=$(ps -axo comm= 2>/dev/null | grep -E 'cloudflared|ngrok|frpc' | sort -u | tr '\n' ' ')
if [ -n "$tn" ]; then
  emit SEC-30 warn "$tn" "none" "tunnel tools running: $tn"
else
  emit SEC-30 pass "none" "none" "no tunnel tools running"
fi

# SEC-31 processes exposing a remote debugging port
dp=$(ps -axwwo comm=,command= 2>/dev/null | grep -E -- '--remote-debugging-port|--inspect=' | grep -v grep | cut -c1-70 | tr '\n' ';')
n_dp=$(printf '%s' "$dp" | grep -c . || true)
if [ "$n_dp" -gt 0 ]; then
  emit SEC-31 warn "$n_dp" "0" "remote debugging ports open: $dp"
else
  emit SEC-31 pass "0" "0" "no remote debugging ports"
fi

# ---------------------------------------------------------------- UPD
if have softwareupdate; then
  rec=$(softwareupdate --list 2>/dev/null | grep -c "Recommended: YES" || true)
  if [ "${rec:-0}" -eq 0 ]; then
    emit UPD-01 pass "0" "0" "no recommended updates pending"
  else
    emit UPD-01 warn "$rec" "0" "softwareupdate --list — see reports for detail"
  fi
else
  unverified UPD-01 "softwareupdate missing" "softwareupdate --list"
fi

if have brew; then
  outdated=$(brew outdated --quiet 2>/dev/null | grep -c . || true)
  openssl_open=$(brew outdated --quiet 2>/dev/null | grep -cx "openssl@3" || true)
  real_outdated=$((outdated - openssl_open))
  if [ "$real_outdated" -le 10 ]; then
    emit UPD-03 pass "$real_outdated" "<=10" "excluding openssl@3 (pinned by decision)"
  else
    emit UPD-03 warn "$real_outdated" "<=10" "brew outdated --quiet"
  fi
  if [ "$openssl_open" -eq 1 ]; then
    emit CFG-03 info "open" "decided" "openssl@3 shows outdated (installed 3.6.4 > formula 3.5.9)"
  else
    emit CFG-03 pass "settled" "decided" "openssl@3 no longer flagged"
  fi
  cask=$(brew outdated --cask --quiet 2>/dev/null | grep -c . || true)
  if [ "$cask" -eq 0 ]; then
    emit UPD-04 pass "0" "0" "casks current"
  else
    emit UPD-04 warn "$cask" "0" "$(brew outdated --cask --quiet 2>/dev/null | tr '\n' ' ')"
  fi
  # captured once: CFG-04 diffs these same lines against its baseline
  DOCTOR_TXT="$(mktemp -t brewdoctor 2>/dev/null || echo "")"
  [ -n "$DOCTOR_TXT" ] && brew doctor >"$DOCTOR_TXT" 2>&1
  docwarn=$(grep -c "^Warning:" "$DOCTOR_TXT" 2>/dev/null || true)
  emit UPD-05 info "$docwarn" "allowlist" "brew doctor warnings — CFG-04 diffs them against the allowlist"
else
  unverified UPD-03 "brew missing" "brew outdated --quiet | wc -l"
fi

# Real versions, readable unprivileged: payloads app + config data bundle.
# (The old pkgutil count was always 0 — XProtect no longer ships as pkgs.)
xp_payloads=$(defaults read /Library/Apple/System/Library/CoreServices/XProtect.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null)
xp_config=$(defaults read /Library/Apple/System/Library/CoreServices/XProtect.bundle/Contents/Resources/XProtect.meta.plist Version 2>/dev/null)
if [ -n "$xp_config" ] || [ -n "$xp_payloads" ]; then
  emit UPD-06 info "payloads ${xp_payloads:-?} · config ${xp_config:-?}" "increasing, never decreasing" "XProtect versions (Apple malware signatures)"
else
  unverified UPD-06 "XProtect version unreadable" "defaults read .../XProtect.bundle/Contents/Resources/XProtect.meta.plist Version"
fi


# ---- UPD-07/08 borrowed from macAssay CHECKS.md (third-party taps, Homebrew env)

taps=$(ls "$(brew --prefix 2>/dev/null)/Library/Taps" 2>/dev/null | tr '\n' ' ')
n_taps=$(printf '%s' "$taps" | wc -w | tr -d ' ')
emit UPD-07 info "$n_taps${taps:+: $taps}" "expected" "third-party Homebrew taps (brew doctor may flag them untrusted)"

be=$(env | grep -cE '^HOMEBREW_(NO_VERIFY_ATTESTATIONS|NO_INSECURE_REDIRECT)=1' || true)
if [ "$be" -gt 0 ]; then
  emit UPD-08 warn "$be" "0" "Homebrew env disables attestations or insecure-redirect checks"
else
  emit UPD-08 pass "0" "0" "Homebrew env keeps attestations enabled"
fi

# ---------------------------------------------------------------- VUL
# SOFA (macadmins/sofa) mirrors Apple's security releases as JSON: one request gives
# the newest release for our macOS major, its CVE list with the actively-exploited
# flag, and — crucially — the per-build device lists. Apple ships a separate build
# per Mac family for one version (27.2.1 exists as 26B131, 26B7131 and 26B8132 at
# once, each scoped to its own SupportedDevices), so a build is only meaningful
# scoped to a platform code. SOFA's `.Latest.Build` is whichever posted last, not
# the one this Mac receives: comparing against it compares across device classes and
# manufactures drift that no install can clear.
#
# The platform code (J293AP, K114cAP, VMA2MACOSAP…) identifies this Mac's model
# family. Every Mac of this model reports the same code — it is not a serial, not a
# UUID, and not unique to this machine.
#
# Being offline is a valid outcome — it degrades to `unverified`, never to a guess.
# VUL-01 start
SOFA_URL="${MYMAC_SOFA_URL:-$(cfg '.sofa.url' 'https://sofafeed.macadmins.io/v2/macos_data_feed.json')}"
SOFA_TIMEOUT="$(cfg '.sofa.timeoutSec' 12)"
# MYMAC_PLATFORM_CODE is a test seam; otherwise ask the shared helper.
vul_platform="${MYMAC_PLATFORM_CODE-}"
if [ -z "${MYMAC_PLATFORM_CODE+set}" ]; then vul_platform=$(board_code); fi
if have curl && have jq; then
  inst_v=$(sw_vers -productVersion)
  inst_b=$(sw_vers -buildVersion)
  major=${inst_v%%.*}
  feed=$(curl -s -m "$SOFA_TIMEOUT" "$SOFA_URL" 2>/dev/null)
  sofa=""
  if [ -n "$feed" ] && printf '%s' "$feed" | jq -e '.OSVersions' >/dev/null 2>&1; then
    # Fields: latest version, newest build overall, release date, CVE count,
    # exploited count, the build THIS Mac's platform code receives, the version of
    # the newest release whose builds include the installed build for this Mac, and
    # how many builds the release spans.
    sofa=$(printf '%s' "$feed" | jq -r --arg major "$major" --arg dev "$vul_platform" --arg ib "$inst_b" '
      [ .OSVersions[] | select(.Latest.ProductVersion | startswith($major + ".")) ] | first
      | if . == null then "none" else
          . as $o
          | ($o.SecurityReleases // []) as $rels
          | ($rels[0] // {}) as $r
          | ([ ($r.Builds // [])[]
               | select($dev != "" and ((.SupportedDevices // []) | index($dev)) != null)
               | .Build ] | first // "") as $db
          | ([ $rels[]
               | select(any((.Builds // [])[];
                   (.Build == $ib) and (((.SupportedDevices // []) | index($dev)) != null)))
               | .ProductVersion ] | first // "") as $ibv
          | [ $o.Latest.ProductVersion, $o.Latest.Build, ($o.Latest.ReleaseDate[0:10]),
              (($r.CVEs // {}) | length),
              ([ ($r.CVEs // {})[] | select(.ActivelyExploited == true) ] | length),
              $db, $ibv, (($r.Builds // []) | length) ]
          | @tsv
        end' 2>/dev/null)
  fi
  if [ -z "$feed" ]; then
    unverified VUL-01 "SOFA feed unreachable" "curl -s $SOFA_URL | jq '.OSVersions[0].Latest'"
  elif ! printf '%s' "$feed" | jq -e '.OSVersions' >/dev/null 2>&1; then
    unverified VUL-01 "SOFA feed returned invalid JSON" "curl -s $SOFA_URL | jq -e '.OSVersions'"
  elif [ -z "$sofa" ] || [ "$sofa" = "none" ]; then
    unverified VUL-01 "no SOFA entry for macOS $major" "curl -s $SOFA_URL | jq '.OSVersions[].Latest.ProductVersion'"
  else
    newest_v=$(printf '%s' "$sofa" | cut -f1)
    newest_b=$(printf '%s' "$sofa" | cut -f2)
    released=$(printf '%s' "$sofa" | cut -f3)
    cves=$(printf '%s' "$sofa" | cut -f4)
    expl=$(printf '%s' "$sofa" | cut -f5)
    device_b=$(printf '%s' "$sofa" | cut -f6)
    ib_rel_v=$(printf '%s' "$sofa" | cut -f7)
    n_builds=$(printf '%s' "$sofa" | cut -f8)
    case "$expl" in ''|*[!0-9]*) expl=0 ;; esac
    case "$n_builds" in ''|*[!0-9]*) n_builds=1 ;; esac
    summary="release $newest_v/$newest_b ($released) spans $n_builds builds and fixes $cves CVEs, $expl exploited"
    if [ -n "$device_b" ] && [ "$inst_b" = "$device_b" ]; then
      # The build this Mac runs is the one Apple scopes to its family in the newest
      # release: the release's fixes are already installed.
      emit VUL-01 pass "$inst_v/$inst_b" "$newest_v/$device_b" \
        "newest for this Mac (platform $vul_platform is on build $device_b) — the $cves CVEs of this release are already fixed"
    elif [ "$inst_v" = "$newest_v" ]; then
      # Same version: a Mac only ever receives its own family's build, so a build
      # that differs from the feed's pick is not a gap to act on. This branch used
      # to be `warn`, which read as a P0 pointing at a full OS reinstall.
      if [ -n "$device_b" ]; then detail="same version as the newest release, whose build for this Mac is $device_b — nothing to install ($summary)"; else detail="same version as the newest release; platform code unreadable so the build cannot be scoped to this Mac ($summary)"; fi
      emit VUL-01 info "$inst_v/$inst_b" "$newest_v/${device_b:-$newest_b}" "$detail"
    elif [ -n "$ib_rel_v" ]; then
      # Genuinely behind: the installed build belongs to an older release *for this
      # same Mac family*, so the newer release's fixes are missing here.
      if [ "$expl" -gt 0 ]; then
        emit VUL-01 fail "$inst_v/$inst_b" "$newest_v/$device_b" \
          "behind for this Mac: its build is still $ib_rel_v's; newest is $newest_v/$device_b — $summary"
      else
        emit VUL-01 warn "$inst_v/$inst_b" "$newest_v/$device_b" \
          "newer release available for this Mac — $summary"
      fi
    else
      # Neither up to date nor provably behind: the installed build is not listed
      # for this Mac in the newest release entry. Say so instead of guessing.
      unverified VUL-01 "installed build $inst_b is not listed for platform ${vul_platform:-<unreadable>} in the $newest_v entry — SOFA may lag; System Settings is authoritative" "sw_vers -productVersion; sw_vers -buildVersion"
    fi
  fi
else
  unverified VUL-01 "curl or jq missing" "curl -s $SOFA_URL | jq '.OSVersions[0].Latest'"
fi
# VUL-01 end

# ---------------------------------------------------------------- HLT
# Precise, not df -h's rounded integer: 13.0% free must not round up to "15 / pass".
# df -k gives 1K blocks; compute used percent from the raw numbers (floored).
disk_k=$(df -k /System/Volumes/Data 2>/dev/null | awk 'NR==2{print $2, $4}')
total_k=${disk_k%% *}
free_k=${disk_k##* }
used_pct=$(awk -v t="${total_k:-0}" -v f="${free_k:-0}" 'BEGIN{ if (t>0) printf "%d", ((t-f)/t)*100; else print 100 }')
free_pct=$((100 - used_pct))
if [ "$free_pct" -lt 5 ]; then
  emit HLT-01 fail "$free_pct" ">=15" "disk critically full (${used_pct}% used)"
elif [ "$free_pct" -lt 15 ]; then
  emit HLT-01 warn "$free_pct" ">=15" "disk low (${used_pct}% used)"
else
  emit HLT-01 pass "$free_pct" ">=15" "disk free percent"
fi

swap=$(sysctl -n vm.swapusage 2>/dev/null || echo "")
swap_pct=0
if [ -n "$swap" ]; then
  s_total=$(printf '%s' "$swap" | sed -E 's/total = ([0-9.]+)M.*/\1/')
  s_used=$(printf '%s' "$swap" | sed -E 's/.*used = ([0-9.]+)M.*/\1/')
  swap_pct=$(awk -v u="$s_used" -v t="$s_total" 'BEGIN{ if (t>0) printf "%d", (u/t)*100; else print 0 }')
fi
if [ "$swap_pct" -ge 95 ]; then
  emit HLT-02 fail "$swap_pct" "<80" "swap saturated: $swap"
elif [ "$swap_pct" -ge 80 ]; then
  emit HLT-02 warn "$swap_pct" "<80" "swap pressure: $swap"
else
  emit HLT-02 pass "$swap_pct" "<80" "swap used percent"
fi

up_raw=$(uptime 2>/dev/null)
up_days=$(printf '%s' "$up_raw" | sed -nE 's/.* up ([0-9]+) days.*/\1/p')
[ -z "$up_days" ] && up_days=0
if [ "$up_days" -ge 30 ]; then
  emit HLT-03 warn "$up_days" "<30" "uptime days — a restart clears swap"
else
  emit HLT-03 pass "$up_days" "<30" "uptime days"
fi

smart=$(diskutil info disk0 2>/dev/null | awk -F: '/SMART Status/{gsub(/^ +| +$/,"",$2); print $2}')
if [ "$smart" = "Verified" ]; then
  emit HLT-04 pass "$smart" "Verified" "SSD SMART status"
else
  emit HLT-04 fail "${smart:-unknown}" "Verified" "diskutil info disk0"
fi

batt_cap=$(system_profiler SPPowerDataType 2>/dev/null | awk -F: '/Maximum Capacity/{gsub(/[ %]/,"",$2); print $2}')
batt_cond=$(system_profiler SPPowerDataType 2>/dev/null | awk -F: '/Condition:/{gsub(/^ +| +$/,"",$2); print $2}')
if [ "${batt_cap:-100}" -ge 80 ] && [ "${batt_cond:-Normal}" = "Normal" ]; then
  emit HLT-05 pass "${batt_cap}%/${batt_cond}" ">=80%/Normal" "battery"
elif [ -n "${batt_cap:-}" ]; then
  emit HLT-05 warn "${batt_cap}%/${batt_cond}" ">=80%/Normal" "battery capacity or condition degraded"
else
  unverified HLT-05 "no battery data" "system_profiler SPPowerDataType"
fi

if pmset -g therm 2>/dev/null | grep -q "CPU_Speed_Limit"; then
  emit HLT-06 warn "throttling" "100" "$(pmset -g therm 2>/dev/null | grep CPU_Speed_Limit | tr -d ' ')"
else
  emit HLT-06 pass "ok" "100" "no thermal throttling recorded"
fi

crashes=$(find "$HOME/Library/Logs/DiagnosticReports" -name "*.ips" -mtime -2 -not -path "*Retired*" 2>/dev/null | grep -c . || true)
if [ "$crashes" -gt 0 ]; then
  emit HLT-07 warn "$crashes" "0" "crash reports in the last 48h"
else
  emit HLT-07 pass "0" "0" "no recent crash reports"
fi

# Single sample, not the spec's two samples 60 s apart — that would double stage 1's
# runtime. Recorded in §14.
load1=$(sysctl -n vm.loadavg 2>/dev/null | awk '{gsub(/[{}]/,""); print $1}')
cores=$(sysctl -n hw.ncpu 2>/dev/null || echo 1)
load1=${load1:-0}
if awk -v l="$load1" -v c="$cores" 'BEGIN{exit !(l > 2*c)}'; then
  emit HLT-08 warn "${load1}/${cores}" "<2x cores" "1-min load above 2x cores (single sample)"
else
  emit HLT-08 pass "${load1}/${cores}" "<2x cores" "1-min load (single sample)"
fi


# ---- HLT-09/10 borrowed from macAssay CHECKS.md (panics, OOM events)

panics=$(find /Library/Logs/DiagnosticReports -maxdepth 1 -name '*.panic' -mtime -30 2>/dev/null | wc -l | tr -d ' ')
if [ "${panics:-0}" -gt 0 ]; then
  emit HLT-09 fail "$panics" "0" "kernel panics in the last 30 days"
else
  emit HLT-09 pass "0" "0" "no kernel panics in the last 30 days"
fi

jets=$(find /Library/Logs/DiagnosticReports -maxdepth 2 -name 'JetsamEvent-*' -mtime -7 2>/dev/null | wc -l | tr -d ' ')
if [ "${jets:-0}" -ge 3 ]; then
  emit HLT-10 warn "$jets" "<3" "OOM/Jetsam reports in the last 7 days: $jets"
else
  emit HLT-10 pass "${jets:-0}" "<3" "Jetsam reports in the last 7 days"
fi

# ---------------------------------------------------------------- BKP
dest=$(tmutil destinationinfo 2>/dev/null)
if printf '%s' "$dest" | grep -q "Kind *: *Local"; then
  emit BKP-01 fail "local only" "external" "only a local Time Machine destination exists"
elif printf '%s' "$dest" | grep -q "Name"; then
  emit BKP-01 pass "$(printf '%s' "$dest" | awk -F: '/Name/{gsub(/^ +/,"",$2); print $2; exit}')" "external" "Time Machine destination present"
else
  emit BKP-01 fail "none" "external" "no Time Machine destination configured"
fi

# BKP-02 start — T-37 extracts this block verbatim; keep the anchors
# `tmutil latestbackup` needs Full Disk Access; `tmutil status` does not. So a first
# backup that is running right now must be reported as progress (it was "no backups
# found at all" before, a lie), and a blind latestbackup must say `unverified`
# instead of failing on "none".
latest=$(tmutil latestbackup 2>&1)
latest_rc=$?
st=$(tmutil status 2>/dev/null)
running=$(printf '%s' "$st" | awk -F'= ' '/^[[:space:]]*Running =/ {gsub(/;/,"",$2); print $2; exit}')
first=$(printf '%s' "$st" | awk -F'= ' '/^[[:space:]]*FirstBackup =/ {gsub(/;/,"",$2); print $2; exit}')
if [ "$running" = 1 ]; then
  pct_raw=$(printf '%s' "$st" | sed -n 's/.*[[:space:]]Percent = "\([0-9.]*\)".*/\1/p' | head -1)
  total_b=$(printf '%s' "$st" | sed -n 's/^[[:space:]]*totalBytes = \([0-9][0-9]*\).*/\1/p' | head -1)
  pct=$(printf '%s' "${pct_raw:-0}" | awk '{printf "%.1f", $1 * 100}')
  gib=$(printf '%s' "${total_b:-0}" | awk '{printf "%d", $1 / 1073741824}')
  # tmutil does not populate totalBytes until it knows the size; printing
  # "0.0% of 0 GiB" (reported by the 12:53 analysis) says nothing useful.
  if [ -z "$total_b" ] || [ "$total_b" = 0 ]; then
    prog="${pct}% done, size not yet reported"
  else
    prog="${pct}% of ${gib} GiB"
  fi
  if [ "$first" = 1 ]; then
    emit BKP-02 warn "first backup in progress, $prog" "complete" \
      "let it finish; a first backup of this size takes hours, and starting another would not help"
  else
    emit BKP-02 warn "backup in progress, $prog" "complete" \
      "a backup is running now"
  fi
elif [ "$latest_rc" -ne 0 ]; then
  if printf '%s' "$latest" | grep -qi "Full Disk Access"; then
    unverified BKP-02 "tmutil latestbackup needs Full Disk Access" \
      "System Settings → Privacy & Security → Full Disk Access → add your terminal, then rerun"
  else
    unverified BKP-02 "tmutil latestbackup failed (rc $latest_rc)" "tmutil latestbackup; tmutil destinationinfo"
  fi
elif [ -n "$latest" ]; then
  bdate=$(printf '%s' "$latest" | sed -nE 's/.*\/([0-9]{4}-[0-9]{2}-[0-9]{2})-([0-9]{6}).*/\1 \2/p')
  if [ -n "$bdate" ]; then
    bts=$(date -j -f "%Y-%m-%d %H%M%S" "$bdate" +%s 2>/dev/null || echo 0)
    age_h=$(( ( $(date +%s) - bts ) / 3600 ))
    if [ "$age_h" -gt 168 ]; then
      emit BKP-02 fail "$age_h" "<=48" "latest backup is ${age_h}h old"
    elif [ "$age_h" -gt 48 ]; then
      emit BKP-02 warn "$age_h" "<=48" "latest backup is ${age_h}h old"
    else
      emit BKP-02 pass "$age_h" "<=48" "backup age in hours"
    fi
  else
    # A destination exists but the path carried no timestamp: never go silent.
    unverified BKP-02 "latest backuppath has no timestamp" "tmutil latestbackup"
  fi
else
  emit BKP-02 fail "none" "<=48" "tmutil reports no backup and nothing is running"
fi
# BKP-02 end

if tmutil isexcluded "$HOME/Pictures" 2>/dev/null | grep -q "\[Excluded\]"; then
  emit BKP-04 warn "excluded" "included" "Pictures is excluded from backup"
else
  emit BKP-04 pass "included" "included" "Pictures is in the backup set"
fi


# ---- BKP-05/06 borrowed from macAssay CHECKS.md (AutoBackup flag, local snapshots)

ab=$(defaults read /Library/Preferences/com.apple.TimeMachine AutoBackup 2>/dev/null)
if [ "$ab" = "1" ]; then
  emit BKP-05 pass "on" "on" "Time Machine automatic backups on"
elif [ "$ab" = "0" ]; then
  emit BKP-05 warn "off" "on" "Time Machine AutoBackup is off — user: sudo tmutil enablebackup"
else
  emit BKP-05 info "unset" "on" "AutoBackup key absent (no destination configured)"
fi

snaps=$(tmutil listlocalsnapshots / 2>/dev/null | grep -c 'com.apple.TimeMachine' || true)
# grep -c, not wc -l: tmutil always prints "Snapshots for disk /:" — counting lines
# reported one phantom snapshot when there were none.
emit BKP-06 info "${snaps:-0}" "expected" "local APFS snapshots — reclaimable with tmutil deletelocalsnapshots"

# ---------------------------------------------------------------- SRV
code=$(curl -s -m 3 -o /dev/null -w "%{http_code}" http://127.0.0.1:8384/ 2>/dev/null || echo "000")
if [ "$code" = "200" ]; then
  emit SRV-01 pass "$code" "200" "syncthing responding"
else
  emit SRV-01 warn "$code" "200" "syncthing not answering on 8384"
fi

started_services=$(brew services list 2>/dev/null | awk '$2=="started"{print $1}' | tr '\n' ' ' | sed 's/ $//')
emit SRV-02 info "${started_services:-none}" "expected" "brew services started"

n_agents=$(( $(ls -1 "$HOME/Library/LaunchAgents" 2>/dev/null | wc -l | tr -d ' ') \
              + $(ls -1 /Library/LaunchAgents 2>/dev/null | wc -l | tr -d ' ') \
              + $(ls -1 /Library/LaunchDaemons 2>/dev/null | wc -l | tr -d ' ') ))
emit SRV-03 info "$n_agents across 3 surfaces" "expected" "launch agents/daemons across user + both /Library surfaces (census — CFG-04 diffs the set against state/allowlists.json)"

items=$(osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null || echo "")
if [ -z "$items" ]; then
  unverified SRV-04 "osascript/Automation permission" "osascript -e 'tell application \"System Events\" to get the name of every login item'"
else
  emit SRV-04 info "$(printf '%s' "$items" | tr ',' ';')" "expected" "login items"
fi

if have docker && docker info >/dev/null 2>&1; then
  emit SRV-05 info "$(docker ps -q 2>/dev/null | grep -c . || echo 0)" "expected" "running containers"
else
  emit SRV-05 info "daemon down" "expected" "docker daemon not running"
fi

# ---------------------------------------------------------------- CFG
py=$(readlink -f "$(command -v python3 2>/dev/null)" 2>/dev/null || echo "missing")
emit CFG-01 info "$py" "baseline" "python3 resolution"

node_v=$(node --version 2>/dev/null || echo "missing")
git_v=$(git --version 2>/dev/null | awk '{print $3}')
emit CFG-02 info "node $node_v; git $git_v; $(brew --version 2>/dev/null | head -1)" "baseline" "toolchain versions (node, git, brew)"

# CFG-04 start
# Additions to the three allowlists, diffed against a baseline the user
# blessed (state/allowlists.json, written by bin/allowlist.sh bless). This
# replaced an `info` row that printed disk free — a duplicate of HLT-01 that
# advertised a comparison nothing performed. No baseline is `unverified`,
# never `pass`.
if [ ! -x "$ROOT/bin/allowlist.sh" ]; then
  unverified CFG-04 "bin/allowlist.sh missing" "bin/allowlist.sh diff"
else
  if [ -n "$DOCTOR_TXT" ] && [ -f "$DOCTOR_TXT" ]; then
    al=$("$ROOT/bin/allowlist.sh" diff --json --base "$STATE/allowlists.json" \
           --doctors-file "$DOCTOR_TXT" 2>/dev/null)
  else
    al=$("$ROOT/bin/allowlist.sh" diff --json --base "$STATE/allowlists.json" 2>/dev/null)
  fi
  if [ -z "$al" ]; then
    unverified CFG-04 "allowlist diff failed" "bin/allowlist.sh diff"
  elif [ "$(printf '%s' "$al" | jq -r '.baseline')" != "true" ]; then
    unverified CFG-04 "no allowlist baseline" \
      "bin/allowlist.sh show, then bin/allowlist.sh bless"
  else
    nadd=$(printf '%s' "$al" | jq -r '.add_count')
    nrem=$(printf '%s' "$al" | jq -r '.rem_count')
    alsum=$(printf '%s' "$al" | jq -r '.summary')
    alnew=$(printf '%s' "$al" | jq -r '
      [.additions | to_entries[] | .key as $k | .value[] | "\($k): \(.)"]
      | join(", ")' | cut -c1-260)
    if [ "$nadd" -gt 0 ]; then
      emit CFG-04 warn "$nadd new" "stable" \
        "$alsum — new: $alnew. Review, then bless (bin/allowlist.sh bless) or revert"
    elif [ "$nrem" -gt 0 ]; then
      emit CFG-04 info "$nrem gone" "stable" \
        "$alsum — baseline entries that no longer exist; prune with bin/allowlist.sh bless"
    else
      emit CFG-04 pass "stable" "stable" "$alsum"
    fi
  fi
fi
# CFG-04 end

# ---------------------------------------------------------------- assemble
duration=$(( $(date +%s) - started ))
json="$REPORTS/checks-$STAMP.json"

jq -R -s --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" --arg host "$(scutil --get LocalHostName 2>/dev/null)" \
      --arg date "$TODAY" --argjson dur "$duration" '
  def rows: split("\n") | map(select(length>0)) | map(split("\t"))
            | map({id: .[0], status: .[1], value: (.[2]//""), expected: (.[3]//""), detail: (.[4]//"")});
  rows as $r
  | {
      schema: 1,
      generatedAt: $ts,
      localDate: $date,
      host: $host,
      durationSec: $dur,
      counts: ($r | group_by(.status) | map({key: .[0].status, value: length}) | from_entries),
      checks: $r
    }' <"$TMP" >"$json" || { echo "daily-check: jq failed to build $json" >&2; exit 3; }

fails=$(jq -r '.counts.fail // 0' "$json")
warns=$(jq -r '.counts.warn // 0' "$json")

# Human log: one line per run, then the non-green rows.
{
  printf '%s  %s  fails=%s warns=%s  %ss\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$json" "$fails" "$warns" "$duration"
  jq -r '.checks[] | select(.status=="fail" or .status=="warn") | "    \(.id) \(.status) value=\(.value) expected=\(.expected) — \(.detail)"' "$json"
} >>"$LOGS/daily-check.log"

if [ "$QUIET" -eq 0 ]; then
  printf 'daily-check: %s (%ss)\n' "$json" "$duration"
  printf '  pass=%s warn=%s fail=%s unverified=%s info=%s\n' \
    "$(jq -r '.counts.pass // 0' "$json")" "$warns" "$fails" \
    "$(jq -r '.counts.unverified // 0' "$json")" "$(jq -r '.counts.info // 0' "$json")"
  jq -r '.checks[] | select(.status=="fail") | "  FAIL  \(.id)  \(.value) (expected \(.expected))"' "$json"
  jq -r '.checks[] | select(.status=="warn") | "  WARN  \(.id)  \(.value) (expected \(.expected))"' "$json"
fi

if [ "$fails" -gt 0 ]; then exit 2; fi
if [ "$warns" -gt 0 ]; then exit 1; fi
exit 0
