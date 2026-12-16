#!/usr/bin/env bats
# touch-id.sh --check against fake PAM files: Touch ID needs pam_tid, and pam_reattach before it
# when the module is installed (sudo inside tmux).

setup() {
  script="$BATS_TEST_DIRNAME/../touch-id.sh"
  dir="$BATS_TEST_TMPDIR"
  printf 'auth       include        sudo_local\n' > "$dir/sudo"
  : > "$dir/pam_reattach.so"
  export PAM_SUDO="$dir/sudo" PAM_SUDO_LOCAL="$dir/sudo_local" PAM_REATTACH="$dir/pam_reattach.so"
}

@test "pam_tid alone is not enough when pam_reattach is installed" {
  printf 'auth       sufficient     pam_tid.so\n' > "$PAM_SUDO_LOCAL"
  run bash "$script" --check
  [ "$status" -eq 1 ]
  [[ $output == *"not configured"* ]]
}

@test "pam_reattach before pam_tid is configured" {
  printf 'auth       optional       %s ignore_ssh\nauth       sufficient     pam_tid.so\n' "$PAM_REATTACH" > "$PAM_SUDO_LOCAL"
  run bash "$script" --check
  [ "$status" -eq 0 ]
  [[ $output == *": configured"* ]]
}

@test "pam_reattach after pam_tid is not configured" {
  printf 'auth       sufficient     pam_tid.so\nauth       optional       %s\n' "$PAM_REATTACH" > "$PAM_SUDO_LOCAL"
  run bash "$script" --check
  [ "$status" -eq 1 ]
}

@test "without pam_reattach installed, pam_tid alone is configured" {
  rm "$PAM_REATTACH"
  printf 'auth       sufficient     pam_tid.so\n' > "$PAM_SUDO_LOCAL"
  run bash "$script" --check
  [ "$status" -eq 0 ]
}

@test "a bare module name is not a PAM line" {
  printf 'auth       sufficient     pam_tid.so\npam_reattach.so\n' > "$PAM_SUDO_LOCAL"
  run bash "$script" --check
  [ "$status" -eq 1 ]
}
