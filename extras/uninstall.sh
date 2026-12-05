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

if [[ -f /etc/mkinitcpio.conf.d/zz-systemd-tpm2.conf || -f /etc/limine-entry-tool.d/95-tpm2-pin.conf ]]; then
  read -rp "Also remove TPM2 boot initramfs drop-ins and rebuild UKI? [y/N]: " ans
  if [[ $ans =~ ^[Yy]$ ]]; then
    dev=$(lsblk -pnro PKNAME /dev/mapper/root 2>/dev/null | head -n1 || true)
    if [[ -b $dev ]]; then
      sudo systemd-cryptenroll --wipe-slot=tpm2 "$dev" || true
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
