#!/usr/bin/env bash
#
# compliance_evidence.sh
# ----------------------
# Manual compliance evidence collector for Linux hosts (built for Arch / omarchy,
# where Vanta's monitoring agent is unsupported, so evidence is gathered by hand).
#
# It prints the LIVE state of three controls and nothing else — no value is
# hardcoded or faked, so the output is usable as audit evidence:
#
#   1. Screen lock / session timeout   (hypridle)
#   2. Full disk encryption            (LUKS)
#   3. Antimalware deploy + activity   (Sophos or ClamAV, auto-detected)
#
# Usage:
#   ./compliance_evidence.sh                       # print to stdout
#   ./compliance_evidence.sh | tee evidence-$(date +%F).txt   # capture to file
#
# The disk-encryption section calls `cryptsetup status`, which needs root for
# device-mapper details, so it uses sudo and will prompt once. Run it from an
# interactive terminal.

set -o pipefail

hr() { printf '\n'; }

# ---------------------------------------------------------------------------
# 1. Screen Lock Configuration
# ---------------------------------------------------------------------------
echo "=== Screen Lock Configuration ==="

idle="$(pgrep -ax hypridle | head -n1)"
if [ -n "$idle" ]; then
    echo "Idle daemon: $idle"
else
    echo "Idle daemon: NOT RUNNING (hypridle absent from process list)"
fi
hr

conf=""
for c in "${XDG_CONFIG_HOME:-$HOME/.config}/hypr/hypridle.conf" \
         "$HOME/.config/hypr/hypridle.conf" \
         "/etc/hypr/hypridle.conf"; do
    [ -f "$c" ] && { conf="$c"; break; }
done

echo "Lock triggers:"
if [ -n "$conf" ]; then
    grep -E '(^|[[:space:]])(lock_cmd|before_sleep_cmd|after_sleep_cmd|inhibit_sleep|timeout|on-timeout|on-resume)[[:space:]]*=' "$conf" \
        | sed 's/^[[:space:]]*//'
    hr
    echo "(source: $conf)"
else
    echo "No hypridle.conf found."
fi
hr

# ---------------------------------------------------------------------------
# 2. Disk Encryption (LUKS)
# ---------------------------------------------------------------------------
echo "=== Disk Encryption (LUKS) ==="
lsblk -o NAME,FSTYPE,MOUNTPOINT,SIZE,TYPE
hr

mappings="$(lsblk -rno NAME,TYPE | awk '$2=="crypt"{print $1}')"
if [ -z "$mappings" ]; then
    echo "No active LUKS (crypt) mappings found."
else
    for m in $mappings; do
        sudo cryptsetup status "/dev/mapper/$m"
        hr
    done
fi
hr

# ---------------------------------------------------------------------------
# 3. Antimalware  (Sophos preferred if present, else ClamAV)
# ---------------------------------------------------------------------------
unit_exists() { systemctl cat "$1" >/dev/null 2>&1; }

if unit_exists sophos-spl.service; then
    echo "=== Antimalware (Sophos) ==="
    systemctl status sophos-spl.service --no-pager
    hr
    journalctl -u sophos-spl.service --no-pager -o short -g 'Started' -n 1 2>/dev/null
    hr
    echo "Running components:"
    if pgrep -a sophos >/dev/null 2>&1; then
        pgrep -a sophos | awk '{print $2}' | xargs -r -n1 basename | sort -u
    else
        echo "(no sophos processes running)"
    fi

elif unit_exists clamav-daemon.service || command -v clamscan >/dev/null 2>&1; then
    echo "=== Antimalware (ClamAV) ==="
    # Engine + signature database version/date (shows DB build once freshclam has run).
    clamscan --version 2>/dev/null
    hr
    for u in clamav-daemon.service clamav-clamonacc.service clamav-freshclam.service; do
        if unit_exists "$u"; then
            printf -- '--- %s ---\n' "$u"
            systemctl status "$u" --no-pager 2>&1 | head -n 6
            hr
        fi
    done
    echo "Signature database:"
    # List whatever DB files exist (.cvd on fresh download, .cld after diffs).
    # Capture to a var so an empty glob (e.g. no .cld yet) can't poison the check.
    dbfiles="$(ls -la --time-style=long-iso /var/lib/clamav/*.cvd /var/lib/clamav/*.cld 2>/dev/null)"
    if [ -n "$dbfiles" ]; then
        printf '%s\n' "$dbfiles"
    else
        echo "  NONE present — freshclam has not downloaded signatures yet."
    fi
    hr
    echo "Running components:"
    if pgrep -a 'clamd|clamonacc|freshclam' >/dev/null 2>&1; then
        pgrep -a 'clamd|clamonacc|freshclam' | awk '{print $2}' | xargs -r -n1 basename | sort -u
    else
        echo "(no clamav processes running)"
    fi
    # Most recent scheduled-scan result, if a scan log exists.
    if [ -f /var/log/clamav/scan.log ]; then
        hr
        echo "Last scheduled scan (tail of /var/log/clamav/scan.log):"
        tail -n 12 /var/log/clamav/scan.log
    fi

else
    echo "=== Antimalware ==="
    echo "No supported antimalware (Sophos or ClamAV) detected on this host."
fi
hr

# ---------------------------------------------------------------------------
# Evidence timestamp
# ---------------------------------------------------------------------------
date
