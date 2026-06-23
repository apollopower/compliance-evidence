# Control 1 — Session timeout / screen lock

## The requirement

> Provide proof of session timeout / screenlock.

The control exists so that an unattended, unlocked machine cannot be used by
someone who walks up to it. Two properties matter to an auditor:

1. An **idle daemon is actually running** (the policy is enforced, not just
   written down).
2. The daemon is **configured to lock** the session after a bounded idle period,
   and to lock before the machine suspends.

## How this machine satisfies it

On Arch / omarchy the idle policy is enforced by
[**hypridle**](https://github.com/hyprwm/hypridle), the Hyprland idle daemon,
driven by `~/.config/hypr/hypridle.conf`. The relevant directives:

| Directive | Role |
|-----------|------|
| `lock_cmd` | Command used to lock the session (omarchy wires this to `omarchy-system-lock`, which also locks 1Password). |
| `before_sleep_cmd` | Locks the session **before** the system suspends, so a closed/suspended laptop is never left unlocked. |
| `inhibit_sleep` | Holds off suspend until the lock has actually engaged. |
| `listener { timeout / on-timeout }` | Idle timers — e.g. start the screensaver after N seconds, then lock the session. |

A typical omarchy configuration starts the screensaver at **5 minutes** and
locks the session at **10 minutes** of inactivity.

## What the collector captures

```
=== Screen Lock Configuration ===
Idle daemon: <pid> /usr/bin/hypridle          <- proves the daemon is running
Lock triggers:
  lock_cmd = ...
  before_sleep_cmd = ...
  inhibit_sleep = ...
  timeout = ... / on-timeout = ...            <- proves it is configured to lock
```

- The **Idle daemon** line is the live PID + path from `pgrep -ax hypridle`. If
  it reads `NOT RUNNING`, the control is failing — the policy isn't enforced.
- The **Lock triggers** block is grepped straight from the active
  `hypridle.conf`, with the source path printed beneath it.

## How to read it / remediate

- ✅ Compliant: a PID is shown **and** there is a `lock_cmd` plus at least one
  `timeout`/`on-timeout` pair that locks.
- ❌ If `hypridle` isn't running: `systemctl --user enable --now hypridle` (or the
  omarchy autostart) and re-run.
- ❌ If the idle timeout is longer than your policy allows: lower the `timeout`
  in the locking `listener {}` block and reload hypridle.
