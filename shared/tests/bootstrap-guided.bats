#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  export STAGE_LOG="$BATS_TEST_TMPDIR/stages"
  mkdir -p "$HOME/.local/bin"
  cat > "$HOME/.local/bin/zsh" <<'SH'
#!/bin/bash
[[ "$2" == apps-fetch ]] && exit 0   # runs in the background, so its place in the log is not fixed
echo "$2" >> "$STAGE_LOG"
echo "$2 guided=${WORKBENCH_GUIDED:-} alone=${WORKBENCH_UNATTENDED:-} root=${WORKBENCH_CLONE_ROOT:-}" >> "$STAGE_LOG.env"
[[ "$2" != "${FAIL_STAGE:-}" ]]
SH
  chmod +x "$HOME/.local/bin/zsh"
}

stages='tools home macos touch-id github secrets-setup apps-admin apps claude agents-office execution github-clone check'

# Runs `all` on a terminal of its own and types the given answers.
in_terminal() {
  printf '#!/bin/bash\n' > "$HOME/.local/bin/caffeinate"
  chmod +x "$HOME/.local/bin/caffeinate"
  python3 - "$ROOT/bootstrap.sh" "$@" <<'PY'
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execv("/bin/zsh", ["zsh", sys.argv[1], "all"])
os.write(fd, "".join(a + "\n" for a in sys.argv[2:]).encode())
out = b""
while True:
    try:
        part = os.read(fd, 4096)
    except OSError:
        break
    if not part:
        break
    out += part
print(out.decode())
sys.exit(os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1]))
PY
}

@test "guided setup asks first, then runs what needs you before what does not" {
  run in_terminal '~/Code' y y
  [ "$status" -eq 0 ]
  [ "$(cat "$STAGE_LOG")" = "$(printf '%s\n' $stages)" ]
  grep -qx "apps-admin guided=1 alone= root=$HOME/Code" "$STAGE_LOG.env"
  grep -qx "apps guided=1 alone=1 root=$HOME/Code" "$STAGE_LOG.env"
}

@test "guided setup leaves secrets out when the recovery keys are not at hand" {
  run in_terminal '' n y
  [ "$status" -eq 0 ]
  ! grep -qx secrets-setup "$STAGE_LOG"
  grep -qx "github-clone guided=1 alone=1 root=$HOME/Projects" "$STAGE_LOG.env"
}

@test "guided setup changes nothing when not confirmed" {
  run in_terminal '' y n
  [ "$status" -eq 1 ]
  [[ $output == *"Nothing was changed"* ]]
  [ ! -e "$STAGE_LOG" ]
}

@test "on its own, apps leaves nothing that asks for a password" {
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
  export BREW_LOG="$BATS_TEST_TMPDIR/brew-log"
  run env WORKBENCH_UNATTENDED=1 /bin/zsh -c '
    source "$1"; repo=$2
    ensure_homebrew() { :; }
    command() { [[ $2 != rscode ]] && builtin command "$@"; }
    missing_admin_casks() { print kicad; }
    brew() {
      case "$1 $2" in
        "bundle list") print -l kicad freecad ;;
        "list --cask") return 1 ;;
        "install --cask") print -r -- "$4" >> "$BREW_LOG" ;;
        "bundle install") print -r -- "skip $HOMEBREW_BUNDLE_CASK_SKIP / $HOMEBREW_BUNDLE_MAS_SKIP" >> "$BREW_LOG" ;;
      esac
    }
    step_apps
  ' _ "$BATS_TEST_TMPDIR/functions.zsh" "$ROOT"
  [ "$status" -eq 0 ]
  [ "$(cat "$BREW_LOG")" = "freecad
skip kicad / $(sed -nE 's/^mas .*id: *([0-9]+).*/\1/p' "$ROOT/Brewfile" | paste -sd ' ' -)" ]
}

@test "a machine label already taken by any owner gets a number" {
  mkdir -p "$HOME/.secrets-a/recipients/se" "$HOME/.secrets-b/recipients/dev"
  touch "$HOME/.secrets-a/recipients/se/Mac.txt" "$HOME/.secrets-b/recipients/dev/Mac-2.txt"
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
  run /bin/zsh -c 'source "$1"; free_host_label Mac a b; free_host_label Other a b' _ "$BATS_TEST_TMPDIR/functions.zsh"
  [ "$status" -eq 0 ]
  [ "$output" = "Mac-3
Other" ]
}

ssh_backup() {
  checkout="$HOME/.secrets-mayankgautam-me"
  mkdir -p "$checkout/personal-ssh/keys" "$HOME/.config/project-standard/age"
  git init -q "$checkout"
  printf '{"sops":{"age":[{"recipient":"%s"}]}}\n' "$1" > "$checkout/personal-ssh/keys/id_ed25519.sops"
  git -C "$checkout" add .
  git -C "$checkout" -c user.name=Test -c user.email=test@example.com commit -qm fixture
  touch "$HOME/.config/project-standard/age/se.txt"
  printf '#!/bin/bash\necho age1thismac\n' > "$HOME/.local/bin/age-plugin-se"
  printf '#!/bin/bash\ncat >/dev/null\necho "opened with ${SOPS_AGE_KEY_FILE:+touch}${SOPS_AGE_KEY:+recovery}"\n' > "$HOME/.local/bin/sops"
  chmod +x "$HOME/.local/bin/age-plugin-se" "$HOME/.local/bin/sops"
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
  run /bin/zsh -c 'source "$1"; prompt_recovery_key() { recovery_key=AGE-SECRET-KEY-1TEST; }; step_restore_ssh' _ "$BATS_TEST_TMPDIR/functions.zsh"
}

@test "an enrolled Mac restores the SSH key with Touch ID, not the recovery key" {
  ssh_backup age1thismac
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.ssh/id_ed25519")" = "opened with touch" ]
  [ "$(stat -f %Lp "$HOME/.ssh/id_ed25519")" = 600 ]
}

@test "a Mac the SSH backup is not encrypted to asks for the recovery key" {
  ssh_backup age1another
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.ssh/id_ed25519")" = "opened with recovery" ]
}

@test "without a terminal, setup invokes each stage followed by full verification" {
  run /bin/zsh "$ROOT/bootstrap.sh" all </dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$STAGE_LOG")" = "$(printf '%s\n' $stages)" ]
}

@test "GitHub failure skips dependent tasks but still runs final check" {
  export FAIL_STAGE=github
  run /bin/zsh "$ROOT/bootstrap.sh" all </dev/null
  [ "$status" -eq 1 ]
  ! grep -qx secrets-setup "$STAGE_LOG"
  ! grep -qx github-clone "$STAGE_LOG"
  grep -qx execution "$STAGE_LOG"
  [ "$(tail -1 "$STAGE_LOG")" = check ]
}

@test "repository mapping, exclusions and collision handling (offline)" {
  run python3 "$ROOT/shared/tests/github-setup-test.py"
  [ "$status" -eq 0 ]
}

@test "Claude Code uses Homebrew and backs up the legacy native symlink only after verification" {
  export MOCK_BREW_PREFIX="$HOME/mock-brew"
  export BREW_LOG="$BATS_TEST_TMPDIR/brew-log"
  mkdir -p "$MOCK_BREW_PREFIX/bin" "$HOME/.local/share/claude/versions"
  printf '#!/bin/sh\necho version\n' > "$MOCK_BREW_PREFIX/bin/claude"
  chmod +x "$MOCK_BREW_PREFIX/bin/claude"
  printf '#!/bin/sh\nexit 0\n' > "$HOME/.local/share/claude/versions/legacy"
  chmod +x "$HOME/.local/share/claude/versions/legacy"
  ln -s "$HOME/.local/share/claude/versions/legacy" "$HOME/.local/bin/claude"
  # Load functions only, without executing any bootstrap stage.
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
  run /bin/zsh -c '
    source "$1"
    ensure_homebrew() { path=("$HOME/.local/bin" "$MOCK_BREW_PREFIX/bin" $path); }
    brew() {
      case "$1" in
        list) return 1 ;;
        install) print -r -- "$*" >> "$BREW_LOG" ;;
        --prefix) print -r -- "$MOCK_BREW_PREFIX" ;;
      esac
    }
    ensure_claude_cli
    [[ "$(command -v claude)" == "$MOCK_BREW_PREFIX/bin/claude" ]]
  ' _ "$BATS_TEST_TMPDIR/functions.zsh"
  [ "$status" -eq 0 ]
  [ "$(cat "$BREW_LOG")" = "install --cask claude-code@latest" ]
  [ ! -L "$HOME/.local/bin/claude" ]
  [ -L "$(find "$HOME/.workbench-backup" -type l -name claude)" ]
  [ -x "$HOME/.local/share/claude/versions/legacy" ]
}

@test "already enrolled owners skip recovery prompts even after a machine rename" {
  export SE_PUB=age1testse DEV_PUB=age1testdev
  mkdir -p "$HOME/.config/project-standard/age" "$HOME/.ssh"
  touch "$HOME/.config/project-standard/age/se.txt" "$HOME/.ssh/id_ed25519"
  for owner in fabrolabs-innovations i2sage-technologies mayankgautam-me; do
    checkout="$HOME/.secrets-$owner"
    git init -q "$checkout"
    mkdir -p "$checkout/recipients/se" "$checkout/recipients/dev" "$checkout/project"
    printf '%s\n' "$SE_PUB" > "$checkout/recipients/se/old-name.txt"
    printf '%s\n' "$DEV_PUB" > "$checkout/recipients/dev/old-name.txt"
    printf 'sops_age__list_0__map_recipient=%s\nsops_age__list_1__map_recipient=%s\n' "$SE_PUB" "$DEV_PUB" > "$checkout/project/common.env.sops"
    printf 'sops_age__list_0__map_recipient=%s\n' "$SE_PUB" > "$checkout/project/production.env.sops"
    git -C "$checkout" add .
    git -C "$checkout" -c user.name=Test -c user.email=test@example.com commit -qm fixture
  done
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
  run /bin/zsh -c '
    source "$1"
    age-plugin-se() { say "$SE_PUB"; }
    security() { say fake-test-key; }
    age-keygen() { cat >/dev/null; say "$DEV_PUB"; }
    confirm() { say "UNEXPECTED PROMPT: $1"; return 1; }
    step_secrets_setup
  ' _ "$BATS_TEST_TMPDIR/functions.zsh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"All secrets repositories are already enrolled"* ]]
  [[ "$output" != *"UNEXPECTED PROMPT"* ]]
  [ "$(cat "$STAGE_LOG")" = secrets-doctor ]
}

@test "registered keys without required file recipient coverage are not treated as fully enrolled" {
  checkout="$HOME/fixture"
  git init -q "$checkout"
  mkdir -p "$checkout/recipients/se" "$checkout/recipients/dev" "$checkout/project"
  printf '%s\n' age1testse > "$checkout/recipients/se/old.txt"
  printf '%s\n' age1testdev > "$checkout/recipients/dev/old.txt"
  printf 'sops_age__list_0__map_recipient=age1testse\n' > "$checkout/project/common.env.sops"
  git -C "$checkout" add .
  git -C "$checkout" -c user.name=Test -c user.email=test@example.com commit -qm fixture
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
  run /bin/zsh -c '
    source "$1"
    [[ "$(secrets_registered_host "$HOME/fixture" age1testse age1testdev)" == old ]]
    ! secrets_recipient_coverage "$HOME/fixture" age1testse age1testdev
  ' _ "$BATS_TEST_TMPDIR/functions.zsh"
  [ "$status" -eq 0 ]
}

@test "lock refuses to empty versions.lock when nothing is installed" {
  # A copy of bootstrap.sh, so a regression can only touch a scratch lock file.
  mkdir -p "$BATS_TEST_TMPDIR/repo/claude"
  cp "$ROOT/bootstrap.sh" "$BATS_TEST_TMPDIR/repo/"
  printf 'skill keep me\n' > "$BATS_TEST_TMPDIR/repo/claude/versions.lock"
  run /bin/zsh "$BATS_TEST_TMPDIR/repo/bootstrap.sh" lock
  [ "$status" -eq 1 ]
  [[ $output == *"left as it is"* ]]
  [ "$(cat "$BATS_TEST_TMPDIR/repo/claude/versions.lock")" = "skill keep me" ]
}

@test "Media Preview is installed only when its file matches the recorded hash" {
  export RSCODE_LOG="$BATS_TEST_TMPDIR/rscode-log"
  touch "$RSCODE_LOG"
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" > "$BATS_TEST_TMPDIR/functions.zsh"
  run /bin/zsh -c '
    source "$1"
    curl() { print -r -- fixture > "$3"; }
    rscode() { print -r -- "$1" >> "$RSCODE_LOG"; }
    install_media_preview && exit 9
    [[ ! -s $RSCODE_LOG ]] || exit 8
    media_sha256=$(print -r -- fixture | shasum -a 256 | cut -d" " -f1)
    install_media_preview
  ' _ "$BATS_TEST_TMPDIR/functions.zsh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"does not match its recorded hash"* ]]
  [ "$(cat "$RSCODE_LOG")" = --install-extension ]
}

@test "a recovery key of either age kind is accepted, anything else is not" {
  sed '/^cmd="/,$d' "$ROOT/bootstrap.sh" | sed 's|</dev/tty|<\&0|' > "$BATS_TEST_TMPDIR/functions.zsh"
  try() { print_key=$1; printf '%s\n' "$print_key" | "$(command -v zsh)" -c 'source "$1"; recovery_key=; prompt_recovery_key' _ "$BATS_TEST_TMPDIR/functions.zsh"; }
  rm "$HOME/.local/bin/zsh"
  run try AGE-SECRET-KEY-1ABC;    [ "$status" -eq 0 ]
  run try AGE-SECRET-KEY-PQ-1ABC; [ "$status" -eq 0 ]
  run try age1publickey;          [ "$status" -eq 2 ]
}
