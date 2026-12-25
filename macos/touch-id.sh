#!/bin/bash
# Run from a real terminal; never modify Apple's sudo PAM stack.
set -euo pipefail
file="${PAM_SUDO_LOCAL:-/etc/pam.d/sudo_local}"
template="${PAM_SUDO_LOCAL_TEMPLATE:-/etc/pam.d/sudo_local.template}"
active='^[[:space:]]*auth[[:space:]]+sufficient[[:space:]]+pam_tid\.so([[:space:]]|$)'
# pam_reattach (Brewfile) lets Touch ID reach sudo inside tmux; it must come before pam_tid.
reattach_so="${PAM_REATTACH:-/opt/homebrew/lib/pam/pam_reattach.so}"
reattach_line="auth       optional       $reattach_so ignore_ssh"
reattach_re='^[[:space:]]*auth[[:space:]]+optional[[:space:]]+[^[:space:]]*pam_reattach\.so([[:space:]]|$)'
want_reattach=0
[[ -f "$reattach_so" ]] && want_reattach=1
sudo_stack="${PAM_SUDO:-/etc/pam.d/sudo}"
if ! grep -Eq '^[[:space:]]*auth[[:space:]]+include[[:space:]]+sudo_local([[:space:]]|$)' "$sudo_stack"; then
  echo "Touch ID: this macOS sudo stack does not support sudo_local." >&2
  exit 1
fi
configured() {
  grep -Eq "$active" "$1" || return 1
  (( want_reattach == 0 )) && return 0
  # The reattach line must exist and come before the pam_tid line.
  awk -v r="$reattach_re" -v t="$active" '$0 ~ r && !seen { ok=1 } $0 ~ t { seen=1 } END { exit !ok }' "$1"
}
if [[ -f "$file" ]] && configured "$file"; then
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
if (( want_reattach )); then
  # Put one reattach line right before the first pam_tid line, dropping any earlier one.
  awk -v r="$reattach_re" -v t="$active" -v line="$reattach_line" \
    '$0 ~ r { next } $0 ~ t && !done { print line; done=1 } { print }' "$tmp" > "$tmp.new"
  mv "$tmp.new" "$tmp"
fi
echo "Enable Touch ID for sudo while preserving password authentication?"
echo "Command: sudo /usr/bin/install -o root -g wheel -m 0444 $tmp $file"
# `bootstrap.sh all` has already asked.
if [[ ${WORKBENCH_GUIDED:-} == 1 ]]; then answer=y; else read -r -p "Proceed? [y/N] " answer; fi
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
configured "$file"
echo "Touch ID for sudo: configured (register a fingerprint in System Settings)."
