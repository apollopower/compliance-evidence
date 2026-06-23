#!/usr/bin/env bash
#
# compliance_evidence.sh
# ----------------------
# Manual compliance evidence collector for Linux hosts (built for Arch / omarchy,
# where Vanta's monitoring agent is unsupported, so evidence is gathered by hand).
#
# It reports the LIVE state of three controls — no value is hardcoded or faked,
# so the output is usable as audit evidence:
#
#   1. Screen lock / session timeout   (hypridle)
#   2. Full disk encryption            (LUKS)
#   3. Antimalware deploy + activity   (Sophos or ClamAV, auto-detected)
#
# By default it prints to the screen AND saves a dated copy next to the script
# (evidence-YYYY-MM-DD.txt) — that saved file is what you attach to the control.
#
# Usage:
#   ./compliance_evidence.sh             print + save evidence-YYYY-MM-DD.txt
#   ./compliance_evidence.sh PATH        print + save to PATH
#   ./compliance_evidence.sh -           print only, do not save
#   ./compliance_evidence.sh -h|--help   show this help
#
# The disk-encryption section needs root (cryptsetup reads device-mapper); the
# script caches sudo up front so the password prompt stays out of the saved file.

set -o pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
    cat <<'EOF'
Usage:
  compliance_evidence.sh             print + save evidence-YYYY-MM-DD.txt (next to script)
  compliance_evidence.sh PATH        print + save to PATH
  compliance_evidence.sh -           print only, do not save
  compliance_evidence.sh -h|--help   show this help
EOF
}

OUTFILE="$SCRIPT_DIR/evidence-$(date +%F).txt"
case "${1:-}" in
    -h|--help)  usage; exit 0 ;;
    -|--stdout) OUTFILE="" ;;
    "")         : ;;            # default: save dated file next to script
    *)          OUTFILE="$1" ;; # explicit path
esac

hr() { printf '\n'; }
unit_exists() { systemctl cat "$1" >/dev/null 2>&1; }

# Cache sudo BEFORE capturing output — only if there's a LUKS volume to inspect —
# so the "[sudo] password" prompt never lands inside the evidence file.
if lsblk -rno TYPE 2>/dev/null | grep -qx crypt; then
    if ! sudo -n true 2>/dev/null; then
        echo "Disk-encryption detail needs root — caching sudo (prompt stays out of the file)…" >&2
        sudo -v || echo "WARNING: sudo unavailable; LUKS cipher detail will be limited." >&2
    fi
fi

# ---------------------------------------------------------------------------
# All evidence output is produced here, so it can be tee'd to a file as a whole.
# ---------------------------------------------------------------------------
collect() {
    # --- 1. Screen Lock Configuration --------------------------------------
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

    # --- 2. Disk Encryption (LUKS) -----------------------------------------
    echo "=== Disk Encryption (LUKS) ==="
    lsblk -o NAME,FSTYPE,MOUNTPOINT,SIZE,TYPE
    hr

    mappings="$(lsblk -rno NAME,TYPE | awk '$2=="crypt"{print $1}')"
    if [ -z "$mappings" ]; then
        echo "No active LUKS (crypt) mappings found."
    else
        for m in $mappings; do
            if ! sudo -n cryptsetup status "/dev/mapper/$m" 2>/dev/null; then
                echo "/dev/mapper/$m is an active LUKS volume."
                echo "  (re-run with sudo available to include cipher/keysize detail)"
            fi
            hr
        done
    fi
    hr

    # --- 3. Antimalware (Sophos preferred if present, else ClamAV) ---------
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
        # Engine + signature DB version/date (shows DB build once freshclam has run).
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

    # --- Evidence timestamp ------------------------------------------------
    date
}

if [ -n "$OUTFILE" ]; then
    collect | tee "$OUTFILE"
    printf '\nEvidence saved to: %s\n' "$OUTFILE"
else
    collect
fi
