# Omarchy PIN Lock Screen

A Windows Hello-style fixed-length **PIN lock screen plugin** for [Omarchy](https://omarchy.org/) (Quickshell), backed by [`pam_pinlock`](https://github.com/saltnpepper97/pam_pinlock) (Argon2id hashing + brute-force lockout), with seamless system password fallback, fingerprint support, and optional **TPM 2.0 + PIN** LUKS2 boot unlock.

![Omarchy PIN Lock Screen preview](preview.png)

## Features

- **Fixed-length PIN boxes with auto-submit**: Type your 4–12 digit PIN and unlock immediately without pressing Enter (manual Enter mode also supported).
- **IME-safe numeric input**: Digits (`0–9` & numpad) work reliably even when a non-Latin IME (e.g. Korean Hangul) is active.
- **Instant password fallback (`Tab` or click)**: Switch between PIN and standard system password at any time. Automatically falls back to password after 5 wrong PIN attempts.
- **Update-safe PAM architecture**: Uses a dedicated `/etc/pam.d/omarchy-lock-pin` service and leaves `/etc/pam.d/omarchy-lock-password` untouched so `omarchy update` never breaks your setup.
- **Safe by default**: If no PIN is enrolled or PAM is not configured, the lock screen automatically starts in standard password mode — you can never be locked out.
- **Native Omarchy theme & i18n**: Matches `Commons.Color.lock.*`, wallpaper blur, video wallpaper posters, fingerprint indicators, and live language switching (`en`, `ko`).
- **Optional TPM 2.0 boot unlock**: Includes drop-in setup for `systemd` + `sd-encrypt` + `systemd-cryptenroll` so LUKS2 full-disk encryption can either auto-unlock into the PIN lock screen on boot (`omarchy-pin boot-auto`) or prompt for a TPM2-backed PIN once in text mode (`omarchy-pin boot-enroll`), while keeping your full passphrase as emergency recovery.

## Requirements

- Omarchy (Quickshell-based `omarchy-shell` with `omarchy.lock`)
- [`pam_pinlock`](https://aur.archlinux.org/packages/pam_pinlock) (AUR, installed automatically by `extras/setup.sh`)
- Optional for boot PIN: TPM 2.0 (`/dev/tpmrm0`), LUKS2 root, Limine (`limine-update`), and `sd-encrypt` / `sd-btrfs-overlayfs` mkinitcpio hooks

## Installation

### 1. Install the shell plugin

```bash
omarchy plugin add https://github.com/dungeonkim/omarchy-pin-lock.git --enable
```

### 2. Run the setup helper

Installs `pam_pinlock`, creates `/etc/pinlock.conf` and `/etc/pam.d/omarchy-lock-pin`, installs the `omarchy-pin` CLI to `~/.local/bin/omarchy-pin`, and optionally configures TPM 2.0 + PIN boot unlock:

```bash
bash ~/.config/omarchy/plugins/io.github.dungeonkim.pin-lock/extras/setup.sh
```

### 3. Enroll your PIN

```bash
omarchy-pin setup
```

This guides you through:
1. Setting your 4–12 digit lock-screen PIN (the UI box count automatically matches your PIN length).
2. *(Optional)* Configuring boot behavior:
   - **Auto-unlock + Lock-on-boot (`boot-auto`, recommended)**: Unlocks LUKS2 via TPM 2.0 automatically and immediately shows the PIN lock screen on boot (identical to waking from suspend).
   - **Boot TPM2 + PIN (`boot-enroll`)**: Prompts for your PIN once in text mode at LUKS2 unlock, then boots straight to the desktop.

## Usage (`omarchy-pin`)

```bash
omarchy-pin setup        # Interactive lock-screen PIN + optional boot TPM2 PIN setup
omarchy-pin set          # Set or change lock-screen PIN (auto-submit)
omarchy-pin set-manual   # Set or change lock-screen PIN (press Enter to submit)
omarchy-pin preview      # Live preview of the PIN lock screen (Tab: switch mode, Esc/click: close)
omarchy-pin status       # Show plugin, PAM, PIN enrollment, and TPM2 status
omarchy-pin unlock       # Clear pam_pinlock rate-limit / lockout state
omarchy-pin remove       # Remove lock-screen PIN (reverts to password mode)
omarchy-pin boot-auto    # TPM 2.0 auto-unlock + show PIN lock screen immediately on boot
omarchy-pin boot-enroll  # Enroll or change LUKS2 TPM 2.0 + PIN (single text-mode prompt)
omarchy-pin boot-remove  # Wipe TPM 2.0 slot from LUKS2 (reverts boot to full passphrase)
```

### Configuration (`~/.config/omarchy/pinlock.json`)

```json
{
  "enabled": true,
  "pinLength": 4,
  "autoSubmit": true,
  "lockOnBoot": false
}
```

Changes hot-reload automatically.

## Security Notes

- Lock-screen PINs are stored as **Argon2id** hashes in `~/.pinlock/$USER.pin` (mode `0600`) with rate limiting and 5-attempt lockout configured in `/etc/pinlock.conf`.
- `sudo`, `polkit`, and SSH still require your full system password (or FIDO2/fingerprint if configured).
- Boot TPM 2.0 + PIN binds the PIN to hardware PCR 7 (`--tpm2-pcrs=7 --tpm2-with-pin=yes`), providing TPM hardware dictionary-attack protection while staying valid across kernel updates. Your original LUKS passphrase remains intact as a recovery fallback.

## Uninstall

```bash
bash ~/.config/omarchy/plugins/io.github.dungeonkim.pin-lock/extras/uninstall.sh
omarchy plugin remove io.github.dungeonkim.pin-lock
omarchy restart shell
```

Removing the plugin automatically re-enables the built-in `omarchy.lock` service.

## License

[MIT](LICENSE)
