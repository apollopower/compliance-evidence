# compliance-evidence

[![lint](https://github.com/apollopower/compliance-evidence/actions/workflows/lint.yml/badge.svg)](https://github.com/apollopower/compliance-evidence/actions/workflows/lint.yml)

A small, honest evidence collector for manual security-compliance reviews on
Linux hosts that aren't supported by an automated monitoring agent (built for
**Arch Linux / [omarchy](https://omarchy.org)**, where the Vanta agent doesn't run).

It reports the **live state** of three controls and nothing else. Every value is
read from the running system at execution time — nothing is hardcoded or
synthesised — so the output stands on its own as audit evidence. Run it each
quarter; it saves a dated file you attach to the relevant control.

| # | Control | What it proves | Source of truth |
|---|---------|----------------|-----------------|
| 1 | Session timeout / screen lock | Idle daemon is running and configured to lock | `hypridle` + `~/.config/hypr/hypridle.conf` |
| 2 | Full disk encryption | Root volume is LUKS2-encrypted | `lsblk` + `cryptsetup status` |
| 3 | Antimalware deployment + activity | A modern AV is installed, running, and updating | `systemctl` for Sophos **or** ClamAV |

Each control has its own write-up in [`docs/`](docs/) explaining the requirement,
how this machine satisfies it, and how to read the collected output.

## Requirements

- `bash`, `coreutils`, `util-linux` (`lsblk`), `cryptsetup`, `systemd`
- `hypridle` (omarchy default) for the screen-lock section
- One antimalware product for section 3:
  - **Sophos Linux Protection** (`sophos-spl.service`), or
  - **ClamAV** (`clamav` package — daemon, freshclam, clamonacc)
- `sudo` rights (only the disk-encryption section needs root)

Tested on Arch Linux + omarchy with `hypridle`, LUKS2, and ClamAV 1.5.2. The
collector degrades gracefully on hosts missing a component (it reports what's
absent rather than failing).

## Usage

```bash
chmod +x compliance_evidence.sh

# Default: prints to the screen AND saves evidence-YYYY-MM-DD.txt next to the
# script. That saved file is what you attach to the control.
./compliance_evidence.sh

# Save to a specific path instead:
./compliance_evidence.sh /path/to/evidence.txt

# Print only, don't save a file:
./compliance_evidence.sh -
```

Run it from an **interactive terminal** — the disk-encryption section reads
device-mapper via `cryptsetup`, so the script caches `sudo` up front (prompting
once). The password prompt is kept out of the saved evidence file.

A sanitised illustration of the output lives in
[`examples/sample-evidence.txt`](examples/sample-evidence.txt).

## Antimalware setup (ClamAV)

ClamAV ships disabled with no signatures. To make section 3 report a
deployed-and-active product, run the idempotent helper — it downloads
signatures and enables the updater, the `clamd` engine, real-time on-access
scanning (log-only), and a weekly scan timer:

```bash
sudo bash scripts/enable-clamav.sh
```

It backs up `clamd.conf` before editing and never auto-deletes or moves files.
See [`docs/antimalware.md`](docs/antimalware.md) for the step-by-step breakdown;
sample scan units are in [`systemd/`](systemd/).

## Each quarter

1. Run `./compliance_evidence.sh` (prompts once for sudo).
2. Confirm all three sections read healthy — `docs/` explains how to interpret
   each, and what to fix if one is failing.
3. Attach the generated `evidence-YYYY-MM-DD.txt` to the corresponding Vanta
   control.

That's the whole loop. One-time setup (installing/enabling ClamAV) only needs
doing once per machine; after that it's just step 1–3.

## What this does and doesn't prove

- It captures a **point-in-time snapshot** of configuration and service state —
  it is evidence, not continuous monitoring. Run it on the cadence your control
  requires.
- It confirms antimalware is **deployed, updating, and scanning**; it does not
  benchmark detection quality (see the ClamAV caveats in
  [`docs/antimalware.md`](docs/antimalware.md)).
- It reads state only; it never asserts compliance on your behalf — you review
  the output and decide.

## Honesty & privacy

- The collector only **reads** system state; it makes no changes.
- Generated `evidence-*.txt` files are **gitignored** so machine specifics
  (hostname, device UUID, capacities) never land in version control.
- The docs and the sample output use representative, sanitised values.

## License

[MIT](LICENSE) © Jonas Erthal
