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
