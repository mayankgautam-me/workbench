#!/bin/bash
# Run from a real terminal; never modify Apple's sudo PAM stack.
set -euo pipefail
file=/etc/pam.d/sudo_local
template=/etc/pam.d/sudo_local.template
active='^[[:space:]]*auth[[:space:]]+sufficient[[:space:]]+pam_tid\.so([[:space:]]|$)'
if ! grep -Eq '^[[:space:]]*auth[[:space:]]+include[[:space:]]+sudo_local([[:space:]]|$)' /etc/pam.d/sudo; then
  echo "Touch ID: this macOS sudo stack does not support sudo_local." >&2
  exit 1
fi
if [[ -f "$file" ]] && grep -Eq "$active" "$file"; then
  echo "Touch ID for sudo: configured"
  exit 0
fi
if [[ ${1:-} == --check ]]; then
  echo "Touch ID for sudo: not configured"
  exit 1
fi
if [[ ! -t 0 ]]; then echo "Touch ID: skipped (interactive terminal required)"; exit 0; fi
src=$template
[[ ! -e "$file" ]] || src=$file
[[ -f "$src" && ! -L "$file" ]] || { echo "Unsupported sudo_local configuration"; exit 1; }
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
# Only uncomment Apple's supported entry; preserve all other rules.
sed -E 's/^[[:space:]]*#[[:space:]]*(auth[[:space:]]+sufficient[[:space:]]+pam_tid\.so([[:space:]].*)?)$/\1/' "$src" > "$tmp"
if ! grep -Eq "$active" "$tmp"; then
  echo "No supported Touch ID entry found; inspect sudo_local manually." >&2
  exit 1
fi
echo "Enable Touch ID for sudo while preserving password authentication?"
echo "Command: sudo /usr/bin/install -o root -g wheel -m 0444 $tmp $file"
read -r -p "Proceed? [y/N] " answer
[[ "$answer" == y || "$answer" == yes ]] || { echo "Touch ID skipped"; exit 0; }
if [[ -f "$file" ]]; then
  umask 077
  backup=$(mktemp -d "$HOME/.workbench-backup/touch-id.XXXXXXXX" 2>/dev/null) || {
    mkdir -p "$HOME/.workbench-backup"
    backup=$(mktemp -d "$HOME/.workbench-backup/touch-id.XXXXXXXX")
  }
  cp "$file" "$backup/sudo_local"
  printf 'Undo: sudo /usr/bin/install -o root -g wheel -m 0444 %q %q\n' "$backup/sudo_local" "$file"
else
  echo "Undo: sudo rm /etc/pam.d/sudo_local"
fi
sudo /usr/bin/install -o root -g wheel -m 0444 "$tmp" "$file"
grep -Eq "$active" "$file"
echo "Touch ID for sudo: configured (register a fingerprint in System Settings)."
