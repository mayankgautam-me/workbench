#!/usr/bin/env bats
# bootstrap.sh's Linux path, with pacman, yay and sudo replaced, so it runs on a Mac too.
setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home" WORKBENCH_OS=Linux OMARCHY_PATH="$BATS_TEST_TMPDIR/omarchy"
  export LOG="$BATS_TEST_TMPDIR/log" INSTALLED="$BATS_TEST_TMPDIR/installed"
  bin="$HOME/.local/bin"
  mkdir -p "$bin" "$OMARCHY_PATH"
  touch "$LOG" "$INSTALLED"
  # Repositories have every name in $IN_REPO; the AUR has every name in $IN_AUR.
  cat > "$bin/pacman" <<'SH'
#!/bin/bash
case $1 in
  -T) grep -qxF -- "$2" "$INSTALLED" ;;
  -Si) [[ " $IN_REPO " == *" $2 "* ]] ;;
  -S) echo "pacman $*" >> "$LOG"; [[ -z ${PACMAN_FAILS:-} ]] ;;
esac
SH
  cat > "$bin/yay" <<'SH'
#!/bin/bash
case $1 in
  -Si) [[ " $IN_AUR " == *" $3 "* ]] ;;
  -S) echo "yay $*" >> "$LOG" ;;
esac
SH
  printf '#!/bin/bash\n"$@"\n' > "$bin/sudo"
  chmod +x "$bin"/*
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
}
fn() { zsh -c 'source "$1"; repo=$2; shift 2; "$@"' _ "$BATS_TEST_TMPDIR/functions.zsh" "$ROOT" "$@"; }

@test "installs from the repositories in one go, then the AUR, taking the name each one has" {
  export IN_REPO="mise-bin zsh" IN_AUR="shellcheck-bin"
  run fn install_packages zsh 'mise|mise-bin' 'shellcheck|shellcheck-bin'
  [ "$status" -eq 0 ]
  [ "$(cat "$LOG")" = "pacman -S --needed --noconfirm -- zsh mise-bin
yay -S --needed --aur shellcheck-bin" ]
}

@test "installs nothing when any name of each line is there" {
  printf 'zsh\nmise-bin\n' > "$INSTALLED"
  run fn install_packages zsh 'mise|mise-bin'
  [ "$status" -eq 0 ]
  [ ! -s "$LOG" ]
}

@test "a package nobody has, or a failing pacman, fails the step and names the problem" {
  run fn install_packages nowhere
  [ "$status" -eq 1 ]
  [[ $output == *"failed: nowhere"* ]]
  export IN_REPO=zsh PACMAN_FAILS=1
  run fn install_packages zsh
  [ "$status" -eq 1 ]
  [[ $output == *"update the system first"* ]]
}

@test "every line of linux/packages is a name or names split by |" {
  run fn linux_packages
  [ "$status" -eq 0 ]
  [ "${#lines[@]}" -gt 20 ]
  for line in "${lines[@]}"; do [[ $line =~ ^[a-z0-9.+-]+(\|[a-z0-9.+-]+)*$ ]]; done
}

@test "links home/ and linux/home/, and leaves Omarchy its own configs" {
  run fn home_files
  [[ $output == *"home/.zshrc"* && $output == *"linux/home/.config/git/gh"* ]]
  [[ $output != *"macos/home"* && $output != *"init.lua"* && $output != *"starship.toml"* && $output != *".tmux.conf"* ]]
  [ "$(fn home_dest linux/home/.config/git/gh)" = .config/git/gh ]
  rmdir "$OMARCHY_PATH"   # another Arch system has none to keep
  run fn home_files
  [[ $output == *"init.lua"* && $output == *"starship.toml"* && $output == *".tmux.conf"* ]]
}

@test "a Mac links its own file and everything in home/" {
  WORKBENCH_OS=Darwin run fn home_files
  [[ $output == *"macos/home/.config/git/gh"* && $output == *".tmux.conf"* && $output != *"linux/home"* ]]
}

@test "all runs the Linux steps in order, without the Mac's or secrets" {
  real=$(command -v zsh)
  printf '#!/bin/bash\necho "$2" >> "$LOG"\n' > "$bin/zsh"
  chmod +x "$bin/zsh"
  run "$real" "$ROOT/bootstrap.sh" all </dev/null
  [ "$status" -eq 0 ]
  [ "$(tr '\n' ' ' < "$LOG")" = "tools home github secrets-setup apps claude agents-office execution github-clone check " ]
}

@test "Mac-only commands say so and change nothing" {
  for cmd in apps-admin macos touch-id; do
    run zsh "$ROOT/bootstrap.sh" $cmd
    [ "$status" -eq 1 ]
    [[ $output == *"for a Mac only"* ]]
  done
  [ -z "$(ls -A "$HOME" | grep -v '^.local$')" ]
}

@test "RSCode without a command line is never called: it would open the editor and hang" {
  printf '#!/bin/bash\necho "rscode $*" >> "$LOG"\n' > "$bin/rscode"
  chmod +x "$bin/rscode"
  export RSCODE_APP="$BATS_TEST_TMPDIR/app"
  run zsh -c 'source "$1"; repo=$2; bash() { :; }; step_rscode_extensions' _ "$BATS_TEST_TMPDIR/functions.zsh" "$ROOT"
  [ "$status" -eq 0 ]
  [ ! -s "$LOG" ]
  [[ $output == *"Extensions view: anthropic.claude-code"* && $output == *"Install from VSIX"* ]]
}

@test "all asks for the folder, the secrets and the start, on a terminal" {
  real=$(command -v zsh)
  printf '#!/bin/bash\necho "$2 $WORKBENCH_GUIDED ${WORKBENCH_UNATTENDED:-0} $WORKBENCH_CLONE_ROOT" >> "$LOG"\n' > "$bin/zsh"
  chmod +x "$bin/zsh"
  run python3 - "$real" "$ROOT/bootstrap.sh" <<'PY'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execv(sys.argv[1], ["zsh", sys.argv[2], "all"])
os.write(fd, b"~/Code\nn\ny\n")
try:
    while os.read(fd, 4096):
        pass
except OSError:
    pass
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
  [ "$status" -eq 0 ]
  grep -qx "apps 1 0 $HOME/Code" "$LOG"      # apps may ask: it comes before the part that runs alone
  grep -qx "claude 1 1 $HOME/Code" "$LOG"
  ! grep -q secrets "$LOG"
}

@test "an enrolled Linux computer restores the SSH key with its passphrase, not the recovery key" {
  checkout="$HOME/.secrets-mayankgautam-me"
  key="$HOME/.config/project-standard/age/passphrase.age"
  mkdir -p "$checkout/personal-ssh/keys" "${key%/*}"
  git init -q "$checkout"
  printf '{"sops":{"age":[{"recipient":"age1thispc"}]}}\n' > "$checkout/personal-ssh/keys/id_ed25519.sops"
  git -C "$checkout" add .
  git -C "$checkout" -c user.name=Test -c user.email=test@example.com commit -qm fixture
  echo sealed > "$key"; echo age1thispc > "$key.pub"
  printf '#!/bin/bash\n[[ -z ${WRONG:-} ]] && echo AGE-SECRET-KEY-1OWN\n' > "$bin/age"
  printf '#!/bin/bash\ncat >/dev/null\necho "opened with $SOPS_AGE_KEY"\n' > "$bin/sops"
  chmod +x "$bin/age" "$bin/sops"
  restore() { zsh -c 'source "$1"; [[ $(command uname) == Darwin ]] && os_ln=-h || os_ln=-T
    functions[step_restore_ssh]=${functions[step_restore_ssh]//\/bin\/ln -T/\/bin\/ln $os_ln}
    prompt_recovery_key() { recovery_key=AGE-SECRET-KEY-1RECOVERY; }; step_restore_ssh' _ "$BATS_TEST_TMPDIR/functions.zsh"; }
  run restore
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.ssh/id_ed25519")" = "opened with AGE-SECRET-KEY-1OWN" ]
  [ "$(find "$HOME/.ssh/id_ed25519" -perm 600)" ]
  rm "$HOME/.ssh/id_ed25519"
  WRONG=1 run restore
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.ssh/id_ed25519")" = "opened with AGE-SECRET-KEY-1RECOVERY" ]
}
