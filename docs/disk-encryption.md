# Control 2 — Full disk encryption

## The requirement

> Provide proof of full disk encryption (LUKS, ZFS encryption, ...).

If a device is lost or stolen, full-disk encryption keeps the data at rest
unreadable. The auditor wants to see that the **root/data volume sits on an
encrypted container** and that the encryption is **active**, using a modern
cipher.

## How this machine satisfies it

The system uses **LUKS2** (Linux Unified Key Setup) — the standard block-level
encryption layer on Linux, which omarchy's guided install sets up. The physical
partition holds a `crypto_LUKS` container; at boot it's unlocked into a
device-mapper target that the root filesystem lives on.

The chain looks like:

```
nvme0n1p2  (crypto_LUKS, on disk)  ->  /dev/mapper/root  (LUKS2, unlocked)  ->  btrfs root
```

`aes-xts-plain64` with a 512-bit key is the LUKS2 default and what an auditor
expects to see.

## What the collector captures

Two pieces of live evidence:

1. **Block topology** — `lsblk -o NAME,FSTYPE,MOUNTPOINT,SIZE,TYPE`. The
   encrypted partition shows `FSTYPE=crypto_LUKS` and the unlocked mapping shows
   `TYPE=crypt`:

   ```
   NAME        FSTYPE      MOUNTPOINT   SIZE TYPE
   nvme0n1p2   crypto_LUKS            951.9G part
     root      btrfs       /            951.9G crypt
   ```

   > **Note on the MOUNTPOINT column:** on a btrfs root with subvolumes, `lsblk`
   > shows only *one* of the volume's mount points for the `crypt` device — it may
   > read `/var/log`, `/home`, or another subvolume rather than `/`. That's a
   > cosmetic `lsblk` display detail, not a problem: the same `root` device backs
   > every subvolume, and what proves encryption is the `crypt` TYPE plus the
   > `cryptsetup status` below.

2. **Cipher detail** — `sudo cryptsetup status /dev/mapper/<crypt>` for every
   active crypt mapping:

   ```
   /dev/mapper/root is active and is in use.
     type:    LUKS2
     cipher:  aes-xts-plain64
     keysize: 512 bits
     device:  /dev/nvme0n1p2
     mode:    read/write
   ```

`cryptsetup status` reads device-mapper, so it needs **root** — the script uses
`sudo` and prompts once. It exposes no key material (no passphrase or key bytes),
so the output is safe to attach as evidence.

## How to read it / remediate

- ✅ Compliant: at least one `crypto_LUKS` partition with an active `crypt`
  mapping, and `cryptsetup status` reporting `type: LUKS2` with a strong cipher
  (`aes-xts-plain64`).
- ❌ If no `crypt` line appears, the root volume isn't encrypted — that can't be
  retrofitted in place without a reinstall/migration; re-provision with disk
  encryption enabled.
- ℹ️ `/boot` (EFI, `vfat`) is intentionally unencrypted; only the root/data
  volume needs to be encrypted for this control.
