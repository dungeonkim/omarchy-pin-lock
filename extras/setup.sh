#!/bin/bash
# Setup script for io.github.dungeonkim.pin-lock
# Installs pam_pinlock, configures /etc/pam.d/omarchy-lock-pin, installs omarchy-pin CLI,
# and optionally configures TPM 2.0 + PIN for LUKS2 boot unlock on Limine + Arch/Omarchy.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_PATH="${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/pinlock.json"

green() { printf '\e[32m%s\e[0m\n' "$*"; }
yellow() { printf '\e[33m%s\e[0m\n' "$*"; }
red() { printf '\e[31m%s\e[0m\n' "$*" >&2; }
bold() { printf '\e[1m%s\e[0m\n' "$*"; }

install_pam_pinlock() {
  if [[ -f /usr/lib/security/pam_pinlock.so ]] && command -v pinlockctl >/dev/null 2>&1; then
    green "pam_pinlock is already installed."
    return 0
  fi

  bold "[1/4] Installing pam_pinlock from AUR..."
  if command -v omarchy >/dev/null 2>&1 && omarchy pkg aur add --help >/dev/null 2>&1; then
    omarchy pkg aur add pam_pinlock
  elif command -v yay >/dev/null 2>&1; then
    yay -S --needed pam_pinlock
  elif command -v paru >/dev/null 2>&1; then
    paru -S --needed pam_pinlock
  else
    local build_dir
    build_dir=$(mktemp -d)
    trap 'rm -rf "$build_dir"' RETURN
    git clone --depth=1 https://aur.archlinux.org/pam_pinlock.git "$build_dir/pam_pinlock"
    (cd "$build_dir/pam_pinlock" && makepkg -si --needed)
  fi
}

BACKUP_ROOT="/var/backups/omarchy-pin-lock"

backup_system_file() {
  local src="$1"
  local stage_dir="$2"
  local rel="${src#/}"
  local staged="$stage_dir/$rel"
  local marker="$stage_dir/${rel}.existed"

  mkdir -p "$(dirname "$staged")"
  if sudo test -e "$src"; then
    sudo cp -a "$src" "$staged"
    : >"$marker"
    # Keep a persistent backup of the original pre-install file if not already saved.
    if ! sudo test -e "$BACKUP_ROOT/$rel"; then
      sudo install -dm700 "$BACKUP_ROOT/$(dirname "$rel")"
      sudo cp -a "$src" "$BACKUP_ROOT/$rel"
    fi
  fi
}

restore_system_file() {
  local dst="$1"
  local stage_dir="$2"
  local rel="${dst#/}"
  local staged="$stage_dir/$rel"
  local marker="$stage_dir/${rel}.existed"

  if [[ -f $marker ]]; then
    sudo install -dm755 "$(dirname "$dst")"
    sudo cp -a "$staged" "$dst"
  else
    sudo rm -f "$dst"
  fi
}

configure_pam() {
  bold "[2/4] Configuring /etc/pinlock.conf and /etc/pam.d/omarchy-lock-pin..."
  local stage_dir
  stage_dir=$(mktemp -d)
  chmod 700 "$stage_dir"

  backup_system_file /etc/pinlock.conf "$stage_dir"
  backup_system_file /etc/pam.d/omarchy-lock-pin "$stage_dir"

  rollback_pam() {
    yellow "PAM configuration failed; restoring previous files..."
    restore_system_file /etc/pinlock.conf "$stage_dir" || true
    restore_system_file /etc/pam.d/omarchy-lock-pin "$stage_dir" || true
    rm -rf "$stage_dir"
  }

  if ! sudo install -Dm644 /dev/stdin /etc/pinlock.conf <<'EOF'
# Omarchy Lock Screen PIN configuration (pam_pinlock)
allow_user_config=no

# PIN requirements (4-12 numeric digits)
min_length=4
max_length=12
require_digits_only=yes

# Rate limiting & lockout protection
max_attempts=5
rate_limit_window=60
lockout_window=300
enable_lockout=yes
lockout_duration=300
lockout_fails_auth=yes

# Logging
log_attempts=yes
log_success=yes
log_failures=yes
debug=no
EOF
  then
    rollback_pam
    return 1
  fi

  # Uses a separate PAM service so omarchy update / omarchy-apply-lock never overwrites it.
  if ! sudo install -Dm644 /dev/stdin /etc/pam.d/omarchy-lock-pin <<'EOF'
#%PAM-1.0
auth       required                    pam_pinlock.so
auth       required                    pam_env.so
account    include                     system-local-login
EOF
  then
    rollback_pam
    return 1
  fi

  rm -rf "$stage_dir"
  green "PAM configuration installed."
}

install_cli_and_config() {
  bold "[3/4] Installing omarchy-pin CLI to ~/.local/bin/omarchy-pin..."
  install -Dm755 "$SCRIPT_DIR/omarchy-pin" "$HOME/.local/bin/omarchy-pin"

  if [[ ! -f $CONFIG_PATH ]]; then
    mkdir -p "$(dirname "$CONFIG_PATH")"
    cat >"$CONFIG_PATH" <<'EOF'
{
  "enabled": true,
  "pinLength": 4,
  "autoSubmit": true
}
EOF
  fi
  green "CLI and default config ready."
}

root_luks_device() {
  local root_src dev uuid
  root_src=$(findmnt -nvo SOURCE / 2>/dev/null | sed 's/\[.*\]$//' || true)
  [[ -b $root_src ]] || return 1

  # Verify the running root mount is backed by dm-crypt.
  if ! lsblk -pnrso TYPE "$root_src" 2>/dev/null | grep -qx 'crypt'; then
    return 1
  fi

  # Resolve only the crypto_LUKS backing device in the running root's ancestry.
  dev=$(lsblk -pnrso NAME,FSTYPE "$root_src" 2>/dev/null | awk '$2=="crypto_LUKS" {print $1; exit}')
  [[ -b $dev ]] || return 1

  uuid=$(lsblk -dno UUID "$dev" 2>/dev/null || true)
  [[ -n $uuid ]] || return 1

  echo "$dev"
}

configure_tpm2_boot_optional() {
  bold "[4/4] Optional: TPM 2.0 + PIN for LUKS2 boot unlock"

  local dev uuid
  dev=$(root_luks_device || true)
  if [[ -z $dev || ! -e /dev/tpmrm0 ]] || ! command -v limine-update >/dev/null 2>&1; then
    yellow "Skipping boot TPM2 setup (requires LUKS2 root, /dev/tpmrm0, and limine-update)."
    return 0
  fi

  if [[ ! -f /usr/lib/initcpio/install/sd-encrypt || ! -f /usr/lib/initcpio/install/sd-btrfs-overlayfs ]]; then
    yellow "Skipping boot TPM2 setup (missing sd-encrypt or sd-btrfs-overlayfs mkinitcpio hooks)."
    return 0
  fi

  uuid=$(lsblk -dno UUID "$dev" 2>/dev/null || true)
  if [[ -z $uuid ]]; then
    yellow "Could not detect LUKS UUID for $dev; skipping boot TPM2 setup."
    return 0
  fi

  echo "Detected LUKS2 root volume: $dev (UUID: $uuid) and TPM 2.0 (/dev/tpmrm0)."
  echo "This switches mkinitcpio to systemd + sd-encrypt via drop-ins so you can unlock"
  echo "disk encryption at boot with a TPM2-backed PIN (your passphrase stays as backup)."
  local ans
  read -rp "Configure initramfs/Limine for TPM 2.0 + PIN boot unlock? [y/N]: " ans
  if [[ ! $ans =~ ^[Yy]$ ]]; then
    yellow "Skipped boot TPM2 configuration."
    return 0
  fi

  local stage_dir
  stage_dir=$(mktemp -d)
  chmod 700 "$stage_dir"

  backup_system_file /etc/mkinitcpio.conf.d/zz-systemd-tpm2.conf "$stage_dir"
  backup_system_file /etc/limine-entry-tool.d/95-tpm2-pin.conf "$stage_dir"

  rollback_boot() {
    yellow "Boot TPM2 setup failed; restoring previous boot configuration..."
    restore_system_file /etc/mkinitcpio.conf.d/zz-systemd-tpm2.conf "$stage_dir" || true
    restore_system_file /etc/limine-entry-tool.d/95-tpm2-pin.conf "$stage_dir" || true
    rm -rf "$stage_dir"
    sudo limine-update >/dev/null 2>&1 || true
  }

  if ! sudo install -Dm644 /dev/stdin /etc/mkinitcpio.conf.d/zz-systemd-tpm2.conf <<'EOF'
# Switch Omarchy's busybox encrypt initramfs to systemd + sd-encrypt so LUKS2
# can unlock with TPM 2.0 + PIN at boot while preserving Omarchy's dynamic hooks.
_pin_hooks=()
for _pin_hook in "${HOOKS[@]}"; do
  case "$_pin_hook" in
    udev)
      _pin_hooks+=(systemd)
      ;;
    keymap)
      _pin_hooks+=(sd-vconsole)
      ;;
    consolefont|resume)
      # Covered natively by sd-vconsole and systemd-hibernate-resume
      ;;
    encrypt)
      _pin_hooks+=(sd-encrypt)
      ;;
    btrfs-overlayfs)
      _pin_hooks+=(sd-btrfs-overlayfs)
      ;;
    *)
      _pin_hooks+=("$_pin_hook")
      ;;
  esac
done
HOOKS=("${_pin_hooks[@]}")
unset _pin_hooks _pin_hook
EOF
  then
    rollback_boot
    return 1
  fi

  if ! sudo install -Dm644 /dev/stdin /etc/limine-entry-tool.d/95-tpm2-pin.conf <<EOF
# Enable TPM 2.0 auto-discovery for LUKS2 root volume unlock (falls back to
# standard LUKS passphrase whenever no TPM2 slot is enrolled).
KERNEL_CMDLINE[default]+=" rd.luks.options=${uuid}=discard,no-read-workqueue,tpm2-device=auto"
EOF
  then
    rollback_boot
    return 1
  fi

  echo "Rebuilding UKI with limine-update..."
  if ! sudo limine-update; then
    rollback_boot
    red "limine-update failed; previous boot configuration has been restored."
    return 1
  fi

  rm -rf "$stage_dir"
  green "Boot TPM2 + PIN initramfs ready."
}

main() {
  bold "=== Omarchy PIN Lock Screen Setup ==="
  echo
  install_pam_pinlock
  echo
  configure_pam
  echo
  install_cli_and_config
  echo
  configure_tpm2_boot_optional
  echo

  if command -v omarchy >/dev/null 2>&1; then
    echo "Restarting omarchy-shell so the authentication service reloads..."
    omarchy restart shell || true
  fi

  echo
  green "Setup complete! Now run 'omarchy-pin setup' to enroll your PIN."
  echo "  • Preview UI:   omarchy-pin preview"
  echo "  • Check status: omarchy-pin status"
}

main "$@"
