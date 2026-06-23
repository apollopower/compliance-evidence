#!/usr/bin/env bash
#
# enable-clamav.sh — turn a fresh ClamAV install into a deployed-and-active
# antimalware control on Arch Linux. Idempotent and conservative:
#
#   * downloads/refreshes signatures (freshclam) and enables the auto-updater
#   * enables the resident clamd engine
#   * enables real-time on-access scanning (clamonacc) in LOG-ONLY mode
#     (no auto-move/delete, so a false positive can never relocate your files)
#   * installs a weekly scheduled full-scan timer (also log-only)
#
# It backs up clamd.conf before editing and skips steps already done, so it is
# safe to re-run. Run as root:   sudo bash scripts/enable-clamav.sh
#
set -uo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "This script changes system services — run it with sudo:" >&2
    echo "  sudo bash $0" >&2
    exit 1
fi

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLAMD_CONF=/etc/clamav/clamd.conf
STAMP="$(date +%Y%m%d-%H%M%S)"
fail=0
step() { printf '\n\033[1m[%s]\033[0m %s\n' "$1" "$2"; }

step 1/6 "Ensuring signature database is present…"
if systemctl is-active --quiet clamav-freshclam.service; then
    echo "  clamav-freshclam.service already running — it maintains the DB; skipping manual update."
elif ls /var/lib/clamav/*.cvd /var/lib/clamav/*.cld >/dev/null 2>&1; then
    echo "  signature database already present."
elif freshclam; then
    echo "  signatures downloaded."
else
    echo "  WARNING: freshclam failed (network? mirror?). clamd cannot start without a DB." >&2
    fail=1
fi

step 2/6 "Enabling continuous signature updater…"
systemctl enable --now clamav-freshclam.service || fail=1

step 3/6 "Configuring on-access scanning in clamd.conf…"
MARKER="# --- added by compliance-evidence/scripts/enable-clamav.sh ---"
# Re-runnable: strip any block we added previously (marker line to EOF), then
# re-append a fresh, correct one. Numeric sed address avoids regex escaping.
start="$(grep -nF "$MARKER" "$CLAMD_CONF" | head -n1 | cut -d: -f1)"
if [ -n "$start" ]; then
    cp -a "$CLAMD_CONF" "$CLAMD_CONF.bak-$STAMP"
    sed -i "${start},\$d" "$CLAMD_CONF"
    echo "  refreshed existing managed block (backup: $CLAMD_CONF.bak-$STAMP)"
fi
if grep -qE '^OnAccessIncludePath' "$CLAMD_CONF"; then
    echo "  OnAccessIncludePath already set by you outside our block — leaving config as-is."
else
    [ -f "$CLAMD_CONF.bak-$STAMP" ] || cp -a "$CLAMD_CONF" "$CLAMD_CONF.bak-$STAMP"
    cat >> "$CLAMD_CONF" <<EOF

$MARKER
# Real-time on-access scanning of user data, detection/log only (no blocking).
OnAccessIncludePath /home
OnAccessPrevention no
OnAccessExtraScanning yes
# Exclude the clamd service user and root to prevent infinite scan loops
# (ClamAV requires at least one such exclusion for on-access scanning).
OnAccessExcludeUname clamav
OnAccessExcludeRootUID yes
EOF
    echo "  wrote OnAccess config block  (backup: $CLAMD_CONF.bak-$STAMP)"
fi

step 4/6 "Starting the clamd engine…"
systemctl enable --now clamav-daemon.service || fail=1
systemctl restart clamav-daemon.service || true   # pick up the OnAccess setting

step 5/6 "Enabling real-time on-access scanner (clamonacc), log-only…"
# Override the packaged unit: drop --move=/root/quarantine (no auto-relocation),
# add --fdpass so clamd can scan files owned by other users.
install -d /etc/systemd/system/clamav-clamonacc.service.d
cat > /etc/systemd/system/clamav-clamonacc.service.d/10-compliance.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/sbin/clamonacc -F --fdpass --log=/var/log/clamav/clamonacc.log
EOF
systemctl daemon-reload
systemctl enable clamav-clamonacc.service >/dev/null 2>&1
systemctl restart clamav-clamonacc.service || true

step 6/6 "Installing weekly scheduled full-scan timer…"
install -m644 "$REPO_DIR/systemd/clamav-scan.service" /etc/systemd/system/clamav-scan.service || fail=1
install -m644 "$REPO_DIR/systemd/clamav-scan.timer"   /etc/systemd/system/clamav-scan.timer   || fail=1
systemctl daemon-reload
systemctl enable --now clamav-scan.timer || fail=1

# clamonacc is Type=simple, so a config error surfaces a moment after start —
# let services settle, then judge by real state rather than start return codes.
sleep 2
printf '\n\033[1mFinal state:\033[0m\n'
for u in clamav-freshclam.service clamav-daemon.service clamav-clamonacc.service clamav-scan.timer; do
    state="$(systemctl is-active "$u" 2>/dev/null)"
    printf '  %-32s %s\n' "$u" "$state"
    [ "$state" = active ] || fail=1
done

if [ "$fail" -eq 0 ]; then
    printf '\n\033[32mDone — all components active.\033[0m Re-run the collector to capture evidence.\n'
else
    printf '\n\033[33mFinished with warnings.\033[0m One or more units are not active — see\n'
    printf '  journalctl -u clamav-clamonacc -n 20    (real-time scanner is the usual culprit)\n'
fi
