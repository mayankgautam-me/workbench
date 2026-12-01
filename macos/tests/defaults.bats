#!/usr/bin/env bats

setup() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export MOCK_DEFAULTS_DIR="$BATS_TEST_TMPDIR/preferences"
  mkdir -p "$HOME" "$MOCK_DEFAULTS_DIR" "$BATS_TEST_TMPDIR/bin"
  cp "$BATS_TEST_DIRNAME/mock-defaults.py" "$BATS_TEST_TMPDIR/bin/defaults"
  chmod +x "$BATS_TEST_TMPDIR/bin/defaults"
  for command in killall open sleep; do
    printf '#!/bin/bash\nexit 0\n' > "$BATS_TEST_TMPDIR/bin/$command"
    chmod +x "$BATS_TEST_TMPDIR/bin/$command"
  done
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  script="$BATS_TEST_DIRNAME/../defaults.sh"
  layout="$BATS_TEST_DIRNAME/../dock-layout.sh"
}

@test "a fresh preference store can apply and check the full configuration" {
  run bash "$script"
  [ "$status" -eq 0 ]
  [ -d "$HOME/Pictures/Screenshots" ]
  [ "$(defaults read com.apple.finder AppleShowAllFiles)" = 0 ]
  [ "$(defaults read com.apple.dock contents-immutable)" = 0 ]
  [ "$(defaults read com.apple.dock show-recents)" = 0 ]
  [ "$(defaults read com.apple.screencapture target-screenshot)" = clipboard ]
  [ "$(defaults read com.apple.screencapture location)" = "$HOME/Pictures/Screenshots" ]
  run bash "$script" --check
  [ "$status" -eq 0 ]
}

@test "Dock layout is idempotent and preserves matching pins" {
  run bash "$script"
  [ "$status" -eq 0 ]
  run bash "$layout" apply
  [ "$status" -eq 0 ]
  before=$(wc -l < "$MOCK_DEFAULTS_DIR/writes.log")
  run bash "$layout" apply
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$MOCK_DEFAULTS_DIR/writes.log")" = "$before" ]
  run bash "$layout" --check
  [ "$status" -eq 0 ]
}

@test "check detects preference drift but ignores user-managed Dock pins" {
  run bash "$script"
  [ "$status" -eq 0 ]
  defaults write com.apple.finder AppleShowAllFiles -bool true
  defaults write com.apple.dock persistent-apps '<?xml version="1.0"?><plist version="1.0"><array/></plist>'
  before=$(wc -l < "$MOCK_DEFAULTS_DIR/writes.log")
  run bash "$script" --check
  [ "$status" -eq 1 ]
  [[ "$output" == *'AppleShowAllFiles'* ]]
  [[ "$output" != *'Dock pinned apps'* ]]
  [ "$(wc -l < "$MOCK_DEFAULTS_DIR/writes.log")" = "$before" ]
}

@test "reapplying preferences preserves custom Dock apps and stacks" {
  defaults write com.apple.dock persistent-apps '<?xml version="1.0"?><plist version="1.0"><array><string>custom-app</string></array></plist>'
  defaults write com.apple.dock persistent-others '<?xml version="1.0"?><plist version="1.0"><array><string>custom-stack</string></array></plist>'
  before_apps=$(defaults read com.apple.dock persistent-apps)
  before_stacks=$(defaults read com.apple.dock persistent-others)
  run bash "$script"
  [ "$status" -eq 0 ]
  [ "$(defaults read com.apple.dock persistent-apps)" = "$before_apps" ]
  [ "$(defaults read com.apple.dock persistent-others)" = "$before_stacks" ]
  run bash "$script" --check
  [ "$status" -eq 0 ]
}
