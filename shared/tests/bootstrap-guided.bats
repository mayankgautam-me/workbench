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
  [ "$(cat "$STAGE_LOG")" = "$(printf '%s\n' apps home macos github touch-id secrets-setup github-clone claude agents-office execution orca check)" ]
}

@test "GitHub failure skips dependent tasks but still runs final check" {
  export FAIL_STAGE=github
  run /bin/zsh "$ROOT/bootstrap.sh" all
  [ "$status" -eq 1 ]
  ! grep -qx secrets-setup "$STAGE_LOG"
  ! grep -qx github-clone "$STAGE_LOG"
  grep -qx orca "$STAGE_LOG"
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
  [ "$(cat "$BREW_LOG")" = "install --cask claude-code" ]
  [ ! -L "$HOME/.local/bin/claude" ]
  [ -L "$(find "$HOME/.workbench-backup" -type l -name claude)" ]
  [ -x "$HOME/.local/share/claude/versions/legacy" ]
}
