#!/bin/bash
# Uninstall helper for io.github.dungeonkim.pin-lock

set -euo pipefail

green() { printf '\e[32m%s\e[0m\n' "$*"; }
yellow() { printf '\e[33m%s\e[0m\n' "$*"; }
bold() { printf '\e[1m%s\e[0m\n' "$*"; }

bold "=== Omarchy PIN Lock Screen Uninstall ==="

if command -v pinlockctl >/dev/null 2>&1; then
  pinlockctl remove "$USER" >/dev/null 2>&1 || true
fi

rm -f "$HOME/.local/bin/omarchy-pin"
rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/omarchy/pinlock.json"

if [[ -f /etc/pam.d/omarchy-lock-pin ]]; then
  echo "Removing /etc/pam.d/omarchy-lock-pin..."
  sudo rm -f /etc/pam.d/omarchy-lock-pin
fi

TPM2_STATE_PATH="${XDG_STATE_HOME:-$HOME/.local/state}/omarchy/pinlock-tpm2.env"

verified_root_luks_device() {
  local root_src dev uuid
  root_src=$(findmnt -nvo SOURCE / 2>/dev/null | sed 's/\[.*\]$//' || true)
  [[ -b $root_src ]] || return 1
  lsblk -pnrso TYPE "$root_src" 2>/dev/null | grep -qx 'crypt' || return 1
  dev=$(lsblk -pnrso NAME,FSTYPE "$root_src" 2>/dev/null | awk '$2=="crypto_LUKS" {print $1; exit}')
  [[ -b $dev ]] || return 1
  uuid=$(lsblk -dno UUID "$dev" 2>/dev/null || true)
  [[ -n $uuid ]] || return 1
  echo "$dev"
}

if [[ -f /etc/mkinitcpio.conf.d/zz-systemd-tpm2.conf || -f /etc/limine-entry-tool.d/95-tpm2-pin.conf ]]; then
  read -rp "Also remove TPM2 boot initramfs drop-ins and rebuild UKI? [y/N]: " ans
  if [[ $ans =~ ^[Yy]$ ]]; then
    if dev=$(verified_root_luks_device) && [[ -f $TPM2_STATE_PATH ]]; then
      uuid=$(lsblk -dno UUID "$dev" 2>/dev/null || true)
      stored_uuid=$(awk -F= '$1=="LUKS_UUID" {print $2; exit}' "$TPM2_STATE_PATH" 2>/dev/null || true)
      stored_slot=$(awk -F= '$1=="TPM2_SLOT" {print $2; exit}' "$TPM2_STATE_PATH" 2>/dev/null || true)
      if [[ -n $uuid && $stored_uuid == "$uuid" && $stored_slot =~ ^[0-9]+$ ]]; then
        if sudo systemd-cryptenroll "$dev" 2>/dev/null | awk '$1 ~ /^[0-9]+$/ && $2 == "tpm2" {print $1}' | grep -qx "$stored_slot"; then
          sudo systemd-cryptenroll --wipe-slot="$stored_slot" "$dev" || true
        fi
        rm -f "$TPM2_STATE_PATH"
      else
        yellow "Tracked TPM2 enrollment does not match verified root LUKS device; leaving TPM2 slots untouched."
      fi
    else
      yellow "No plugin-owned TPM2 enrollment record found; leaving existing TPM2 slots untouched."
    fi
    sudo rm -f /etc/mkinitcpio.conf.d/zz-systemd-tpm2.conf /etc/limine-entry-tool.d/95-tpm2-pin.conf
    if command -v limine-update >/dev/null 2>&1; then
      sudo limine-update
    fi
  fi
fi

green "System PIN settings removed."
yellow "To remove the shell plugin and restore stock omarchy.lock, run:"
echo "  omarchy plugin remove io.github.dungeonkim.pin-lock && omarchy restart shell"
