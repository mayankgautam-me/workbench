#!/usr/bin/env bash
# project-standard v1.26 (managed: refresh with the project-standard skill, put project changes in make/local.mk)
#
# The tools a project's Brewfile names, on this machine: Homebrew on a Mac, pacman and the AUR on Arch Linux (Omarchy).
# The Brewfile stays the one list. The table below gives the Arch name where it is another one.
#
#   packages.sh install [BREWFILE]     make setup: brew bundle, or the missing packages from the repositories in one go
#                                      and then the AUR's one by one. pacman needs root: in a terminal sudo asks for the
#                                      password; without one (Claude, a script) the commands are printed, nothing runs.
#   packages.sh missing [BREWFILE]     make doctor on Arch: one line per Brewfile tool that is not installed
#   packages.sh translate TEXT         TEXT with every "brew install [--cask] NAME" as the command for this machine
#
# Bash 3.2 compatible. Tests set STD_PKG_OS and STD_PKG_ARCH (uname -s and uname -m).
set -uo pipefail

# shellcheck source=lib.sh
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

PKG_OS="${STD_PKG_OS:-$(uname -s)}"
PKG_ARCH="${STD_PKG_ARCH:-$(uname -m)}"

# HOMEBREW NAME | ARCH PACKAGES | COMMAND
#   ARCH PACKAGES  the first alternative (separated by /) that the repositories have, else the first the AUR has; + joins
#                  packages that belong together. mac: only a Mac needs it. x86_64:<packages>: no package for ARM.
#   COMMAND        when it is on PATH the tool counts as installed, however it came there (mise, rustup, a download).
#                  Empty: the Homebrew name. -: only the package counts, because another program has the same name.
# A name that is not here is taken from the repositories under the same name, never from the AUR: anyone can upload there.
pkg_table() {
  cat <<'EOF'
age-plugin-se|mac|
android-commandlinetools|x86_64:android-sdk-cmdline-tools-latest|sdkmanager
arduino-cli|arduino-cli|
cocoapods|mac|
docker|docker|
docker-buildx|docker-buildx|-
docker-compose|docker-compose|-
fastlane|mac|
flutter|x86_64:flutter-bin|
freecad|freecad|-
gcc-arm-embedded|arm-none-eabi-gcc+arm-none-eabi-newlib+arm-none-eabi-binutils/gcc-arm-none-eabi-bin|arm-none-eabi-gcc
gerbv|x86_64:gerbv|
gh|github-cli|
hadolint|hadolint-bin|
kicad|kicad+kicad-library+kicad-library-3d|-
libusb|libusb|-
mise|mise/mise-bin|
open-ocd|openocd|openocd
orbstack|docker|docker
probe-rs-tools|probe-rs|probe-rs
protobuf|protobuf|protoc
protoc-gen-go|protoc-gen-go|
rust|rust|cargo
segger-jlink|jlink-software-and-documentation|JLinkExe
shellcheck|shellcheck/shellcheck-bin|
stlink|stlink|st-flash
swiftlint|mac|
temurin@21|jdk21-openjdk|-
tio|tio|
xcbeautify|mac|
yq|go-yq|-
EOF
}
# The names of the table that may come from the AUR, checked by hand when they were added.
PKG_AUR=' android-sdk-cmdline-tools-latest flutter-bin gcc-arm-none-eabi-bin gerbv hadolint-bin jlink-software-and-documentation mise-bin protoc-gen-go shellcheck-bin tio '

pkg_arch() { [ "$PKG_OS" = Linux ] && command -v pacman >/dev/null 2>&1; }

# pkg_row NAME   sets R_PKGS and R_CMD
pkg_row() {
  local row
  row="$(pkg_table | awk -F'|' -v n="$1" '$1 == n { print; exit }')"
  if [ -n "$row" ]; then
    row="${row#*|}"
    R_PKGS="${row%%|*}"
    R_CMD="${row#*|}"
  else
    R_PKGS="$1"
    R_CMD=''
  fi
  [ -n "$R_CMD" ] || R_CMD="$1"
}

# pkg_names [BREWFILE]   its formulae and casks, one per line, without a tap's prefix
pkg_names() {
  awk '$1 == "brew" || $1 == "cask" { n = $2; gsub(/[",]/, "", n); sub(/.*\//, "", n); if (n != "" && !seen[n]++) print n }' "$1"
}

in_repo() { pacman -Si -- "$1" >/dev/null 2>&1; }
is_installed() { pacman -T -- "$1" >/dev/null 2>&1; }

# pkg_resolve NAME   what NAME needs here. Sets R_STATE: have, mac, repo, aur, none (no package for this machine);
# and R_NEED: the packages, separated by blanks.
pkg_resolve() {
  local alts alt p all
  R_NEED=''
  pkg_row "$1"
  case "$R_PKGS" in
    mac)
      R_STATE=mac
      return
      ;;
  esac
  if [ "$R_CMD" != - ] && command -v "$R_CMD" >/dev/null 2>&1; then
    R_STATE=have
    return
  fi
  case "$R_PKGS" in
    x86_64:*)
      if [ "$PKG_ARCH" != x86_64 ]; then
        R_STATE=none
        return
      fi
      R_PKGS="${R_PKGS#x86_64:}"
      ;;
  esac
  alts="$(printf '%s' "$R_PKGS" | tr '/' ' ')"
  for alt in $alts; do
    all=1
    for p in $(printf '%s' "$alt" | tr '+' ' '); do is_installed "$p" || all=0; done
    if [ "$all" = 1 ]; then
      R_STATE=have
      return
    fi
  done
  for alt in $alts; do
    all=1
    for p in $(printf '%s' "$alt" | tr '+' ' '); do in_repo "$p" || all=0; done
    if [ "$all" = 1 ]; then
      R_STATE=repo
      R_NEED="$(printf '%s' "$alt" | tr '+' ' ')"
      return
    fi
  done
  for alt in $alts; do
    case "$PKG_AUR" in
      *" $alt "*)
        R_STATE=aur
        R_NEED="$alt"
        return
        ;;
    esac
  done
  R_STATE=none
}

# pkg_scan BREWFILE   sets S_REPO, S_AUR (packages) and S_NONE (Homebrew names)
pkg_scan() {
  local n
  S_REPO='' S_AUR='' S_NONE=''
  # shellcheck disable=SC2013 # names, one word each
  for n in $(pkg_names "$1"); do
    pkg_resolve "$n"
    case "$R_STATE" in
      repo) S_REPO="$S_REPO${S_REPO:+ }$R_NEED" ;;
      aur) S_AUR="$S_AUR${S_AUR:+ }$R_NEED" ;;
      none) S_NONE="$S_NONE${S_NONE:+ }$n" ;;
    esac
  done
}

pkg_say_none() {
  [ -z "$S_NONE" ] || log_warn "no Arch package known for $PKG_ARCH, install by hand if this project needs it: $S_NONE"
}

pkg_install_arch() {
  local rc=0 p sudo='sudo'
  pkg_scan "$1"
  if [ -z "$S_REPO$S_AUR" ]; then
    log_ok "the Brewfile's tools are installed"
    pkg_say_none
    return 0
  fi
  [ "$(id -u)" != 0 ] || sudo=''
  if [ -n "$sudo" ] && ! [ -t 0 ]; then
    log_warn "tools of the Brewfile are missing, and installing them needs your password. Run in a terminal:"
    [ -z "$S_REPO" ] || printf '  sudo pacman -S --needed %s\n' "$S_REPO" >&2
    [ -z "$S_AUR" ] || printf '  yay -S --needed %s\n' "$S_AUR" >&2
    pkg_say_none
    return 1
  fi
  if [ -n "$S_REPO" ]; then
    log_info "pacman: $S_REPO"
    # shellcheck disable=SC2086 # lists of package names
    $sudo pacman -S --needed --noconfirm -- $S_REPO ||
      { log_warn "pacman failed; update the system first (omarchy update, or sudo pacman -Syu), then make setup again"; rc=1; }
  fi
  if [ -n "$S_AUR" ]; then
    # yay shows each build script and asks; it refuses to run as root
    if [ -z "$sudo" ] || ! command -v yay >/dev/null 2>&1; then
      log_warn "from the AUR, as your own user: yay -S --needed $S_AUR"
      rc=1
    else
      for p in $S_AUR; do
        yay -S --needed --aur "$p" || { log_warn "not installed from the AUR: $p"; rc=1; }
      done
    fi
  fi
  pkg_say_none
  return "$rc"
}

cmd_install() {
  local f="${1:-Brewfile}"
  [ -f "$f" ] || return 0
  if pkg_arch; then
    pkg_install_arch "$f"
  elif command -v brew >/dev/null 2>&1; then
    brew bundle --file="$f"
  else
    log_warn "brew not found; skipped the Brewfile"
  fi
}

cmd_missing() {
  local f="${1:-Brewfile}" n
  [ -f "$f" ] && pkg_arch || return 0
  # shellcheck disable=SC2013
  for n in $(pkg_names "$f"); do
    pkg_resolve "$n"
    case "$R_STATE" in repo | aur) printf '%s\n' "$n" ;; esac
  done
}

# pkg_command NAME   how this machine installs NAME
pkg_command() {
  pkg_resolve "$1"
  case "$R_STATE" in
    repo) printf 'sudo pacman -S %s' "$R_NEED" ;;
    aur) printf 'yay -S %s' "$R_NEED" ;;
    mac) printf '%s is for a Mac only' "$1" ;;
    have) printf '%s is installed' "$1" ;;
    none) printf 'no Arch package known for %s on %s' "$1" "$PKG_ARCH" ;;
  esac
}

cmd_translate() {
  local text="$*" out='' re='brew install (--cask )?([A-Za-z0-9][A-Za-z0-9@/_-]*)'
  if pkg_arch; then
    while [[ $text =~ $re ]]; do
      out="$out${text%%"${BASH_REMATCH[0]}"*}$(pkg_command "${BASH_REMATCH[2]##*/}")"
      text="${text#*"${BASH_REMATCH[0]}"}"
    done
  fi
  printf '%s' "$out$text"
}

case "${1:-}" in
  install | missing | translate)
    cmd="$1"
    shift
    "cmd_$cmd" "$@"
    ;;
  *)
    echo "usage: packages.sh install [BREWFILE] | missing [BREWFILE] | translate TEXT" >&2
    exit 2
    ;;
esac
