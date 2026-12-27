#!/usr/bin/env bats
# The tools of a project's Brewfile (templates/make/bin/packages.sh, 1.26): brew bundle on a Mac, pacman and the AUR on
# Arch. pacman, yay, sudo, id and brew are stubs: $REPO lists what the repositories have, $DONE what is installed.

load helpers

setup() {
  std_setup_env
  P="$BATS_TEST_TMPDIR/proj"
  mkproject "$P" 'PROJECT := demo
PARTS :='
  cd "$P" || return 1
  PK="$P/make/bin/packages.sh"
  REPO="$BATS_TEST_TMPDIR/repo"
  DONE="$BATS_TEST_TMPDIR/done"
  export REPO DONE STD_PKG_OS=Linux STD_PKG_ARCH=aarch64
  : >"$DONE"
  printf '%s\n' cmake ninja go-yq github-cli arm-none-eabi-gcc shellcheck >"$REPO"
  # only the stubs and the system's own tools: what Homebrew installed on this machine does not count
  export PATH="$STUBS:/usr/bin:/bin:/usr/sbin:/sbin"
  stub_cmd pacman 'case "$1" in
    -Si) shift; [ "$1" != -- ] || shift; grep -Fxq -- "$1" "$REPO" ;;
    -T) shift; [ "$1" != -- ] || shift; grep -Fxq -- "$1" "$DONE" ;;
    -S) echo "pacman $*" >>"$STUB_LOG/calls"; for a; do case "$a" in -*) ;; *) echo "$a" >>"$DONE" ;; esac; done ;;
  esac'
  stub_cmd yay 'echo "yay $*" >>"$STUB_LOG/calls"; [ -z "${YAY_FAIL:-}" ]'
  stub_cmd sudo 'echo "sudo $*" >>"$STUB_LOG/calls"; "$@"'
  stub_recorder brew
}

calls() { /bin/cat "$STUB_LOG/calls" 2>/dev/null || true; }

@test "packages: on a Mac install is brew bundle, and the hints stay as they are" {
  printf 'brew "cmake"\n' >Brewfile
  STD_PKG_OS=Darwin run bash "$PK" install
  [ "$status" -eq 0 ] || false
  [[ "$(/bin/cat "$STUB_LOG/brew.argv")" == *$'bundle\n--file=Brewfile'* ]] || false
  [ -z "$(calls)" ] || false
  STD_PKG_OS=Darwin run bash "$PK" translate 'cmake: brew install cmake'
  [ "$output" = 'cmake: brew install cmake' ] || false
  STD_PKG_OS=Darwin run bash "$PK" missing
  [ -z "$output" ] || false
}

@test "packages: neither brew nor pacman skips the Brewfile with a warning, as in CI's containers" {
  printf 'brew "cmake"\n' >Brewfile
  mv "$STUBS/pacman" "$STUBS/brew" "$BATS_TEST_TMPDIR/"
  run bash "$PK" install
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"skipped the Brewfile"* ]] || false
}

@test "packages: on Arch without a terminal the commands are printed and nothing runs" {
  printf '%s\n' 'brew "cmake"' 'brew "yq"  # a comment' 'brew "gh"' 'cask "segger-jlink"' 'brew "age-plugin-se"' >Brewfile
  run bash "$PK" install </dev/null
  [ "$status" -eq 1 ] || false
  [[ "$output" == *"sudo pacman -S --needed cmake go-yq github-cli"* ]] || false
  [[ "$output" == *"yay -S --needed jlink-software-and-documentation"* ]] || false
  [[ "$output" != *age-plugin-se* ]] || false
  [ -z "$(calls)" ] || false
}

@test "packages: on Arch in a terminal the repositories come in one go, then the AUR one by one" {
  printf '%s\n' 'brew "cmake"' 'brew "ninja"' 'cask "segger-jlink"' 'brew "tio"' >Brewfile
  run tty_run '' bash "$PK" install
  [ "$status" -eq 0 ] || false
  [ "$(calls)" = "sudo pacman -S --needed --noconfirm -- cmake ninja
pacman -S --needed --noconfirm -- cmake ninja
yay -S --needed --aur jlink-software-and-documentation
yay -S --needed --aur tio" ] || false
  # a package the AUR could not build makes it fail, and the others are still tried
  : >"$STUB_LOG/calls"
  YAY_FAIL=1 run tty_run '' bash "$PK" install
  [ "$status" -ne 0 ] || false
  [[ "$output" == *"not installed from the AUR: jlink-software-and-documentation"* ]] || false
  [[ "$(calls)" == *"--aur tio"* ]] || false
  [[ "$(calls)" != *pacman* ]] || false
}

@test "packages: installed packages, tools on PATH and Mac-only tools are left out" {
  printf '%s\n' 'brew "cmake"' 'brew "ninja"' 'brew "swiftlint"' 'brew "rust"' >Brewfile
  echo cmake >"$DONE"
  stub_recorder ninja
  stub_recorder cargo
  run bash "$PK" install </dev/null
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"the Brewfile's tools are installed"* ]] || false
  run bash "$PK" missing
  [ -z "$output" ] || false
}

@test "packages: alternatives: the repository's packages when it has all of them, else the AUR's one" {
  # ARM: the repositories have only a part of the compiler
  run bash "$PK" translate 'x: brew install --cask gcc-arm-embedded (or set PREFIX)'
  [ "$output" = 'x: yay -S gcc-arm-none-eabi-bin (or set PREFIX)' ] || false
  printf '%s\n' arm-none-eabi-newlib arm-none-eabi-binutils >>"$REPO"
  run bash "$PK" translate 'x: brew install --cask gcc-arm-embedded (or set PREFIX)'
  [ "$output" = 'x: sudo pacman -S arm-none-eabi-gcc arm-none-eabi-newlib arm-none-eabi-binutils (or set PREFIX)' ] || false
}

@test "packages: a tool with no package for this processor, or an unknown name, is said and never looked for in the AUR" {
  printf '%s\n' 'cask "flutter"' 'brew "someones-tool"' >Brewfile
  run bash "$PK" install </dev/null
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"no Arch package known for aarch64"*"flutter someones-tool"* ]] || false
  [ -z "$(calls)" ] || false
  STD_PKG_ARCH=x86_64 run bash "$PK" install </dev/null
  [[ "$output" == *"yay -S --needed flutter-bin"* ]] || false
}

@test "packages: every brew hint in a line is translated, a tap's prefix is dropped, the rest of the text is kept" {
  run bash "$PK" translate 'gh missing (brew install gh; gh auth login), brew install a/b/cmake, brew install age-plugin-se. 100%s'
  [ "$output" = 'gh missing (sudo pacman -S github-cli; gh auth login), sudo pacman -S cmake, age-plugin-se is for a Mac only. 100%s' ] || false
}

@test "packages: make setup installs them, doctor lists what is missing and its hints name pacman" {
  printf '%s\n' 'brew "cmake"' 'brew "gh"' >Brewfile
  run make setup </dev/null
  [ "$status" -eq 0 ] || false
  [[ "$output" == *"sudo pacman -S --needed cmake github-cli"* ]] || false
  STD_KEY_STORE=linux run make doctor </dev/null
  [[ "$output" == *"tools of the Brewfile not installed: cmake gh (make setup)"* ]] || false
  [[ "$output" == *"sudo pacman -S github-cli; gh auth login"* ]] || false
  [[ "$output" != *"brew install"* ]] || false
  [[ "$output" != *"brew not found"* ]] || false
}

@test "packages: every brew line the scaffold writes has a row, or the same name on Arch" {
  same=' git git-lfs sops age gitleaks act actionlint jq cmake ninja dtc gperf wget ccache dfu-util openocd golangci-lint '
  names="$(sed -n '/^kind_brew()/,/^}/p' "$STD_TEMPLATES/../../scripts/scaffold.sh" | grep -oE '(brew|cask) "[^"]+"' | cut -d'"' -f2)
$(sed -nE 's/^(brew|cask) "([^"]+)".*/\2/p' "$STD_TEMPLATES/../project/Brewfile")"
  [ "$(printf '%s\n' "$names" | wc -l)" -gt 30 ] || false
  for n in $names; do
    [[ "$same" == *" $n "* ]] || grep -q "^$n|" "$PK" || { echo "no Arch name for: $n"; return 1; }
  done
}
