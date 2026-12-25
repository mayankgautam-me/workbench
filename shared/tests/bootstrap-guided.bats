#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  export STAGE_LOG="$BATS_TEST_TMPDIR/stages"
  mkdir -p "$HOME/.local/bin"
  cat > "$HOME/.local/bin/zsh" <<'SH'
#!/bin/bash
echo "$2" >> "$STAGE_LOG"
[[ "$2" != "${FAIL_STAGE:-}" ]]
SH
  chmod +x "$HOME/.local/bin/zsh"
}

@test "guided setup invokes each stage followed by full verification" {
  run /bin/zsh "$ROOT/bootstrap.sh" all
  [ "$status" -eq 0 ]
  [ "$(cat "$STAGE_LOG")" = "$(printf '%s\n' apps home macos github touch-id secrets-setup github-clone claude agents-office execution check)" ]
}

@test "GitHub failure skips dependent tasks but still runs final check" {
  export FAIL_STAGE=github
  run /bin/zsh "$ROOT/bootstrap.sh" all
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
