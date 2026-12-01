#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  unset CODEX_HOME CLAUDE_CONFIG_DIR XDG_CONFIG_HOME COPILOT_HOME
}
@test "fresh home links all supported instruction adapters and shared skills" {
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  for file in .agents/AGENTS.md .codex/AGENTS.md .config/opencode/AGENTS.md .gemini/GEMINI.md .copilot/copilot-instructions.md; do
    [ -L "$HOME/$file" ]
    cmp "$HOME/$file" "$ROOT/shared/AGENTS.md"
  done
  [ -L "$HOME/.claude/CLAUDE.md" ]
  grep -Fq '@~/.workbench/shared/AGENTS.md' "$HOME/.claude/CLAUDE.md"
  for directory in .agents/skills .claude/skills .gemini/skills; do
    for skill in project-standard project-profile; do
      [ -f "$HOME/$directory/$skill/SKILL.md" ]
    done
  done
  run zsh "$ROOT/shared/scripts/link-providers.sh" --check
  [ "$status" -eq 0 ]
}
@test "existing instructions are backed up; provider settings and other skills remain unchanged" {
  mkdir -p "$HOME/.codex" "$HOME/.agents/skills/other"
  echo original > "$HOME/.codex/AGENTS.md"
  echo unchanged > "$HOME/.codex/config.toml"
  echo other > "$HOME/.agents/skills/other/SKILL.md"
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  [ "$(cat "$HOME/.codex/config.toml")" = unchanged ]
  [ "$(cat "$HOME/.agents/skills/other/SKILL.md")" = other ]
  [ "$(cat "$HOME"/.workbench-backup/agents-*/.codex/AGENTS.md)" = original ]
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  [[ "$output" != *"backed up:"* ]]
}
@test "check detects missing links without changing the home" {
  run zsh "$ROOT/shared/scripts/link-providers.sh" --check
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.codex" ]
  [ ! -e "$HOME/.claude" ]
}
@test "shared detector gives neutral project guidance" {
  mkdir -p "$HOME/example"
  echo 'module example.com/project' > "$HOME/example/go.mod"
  run bash "$ROOT/shared/scripts/detect-project.sh" "$HOME/example"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Go services and go test"* ]]
  [[ "$output" != *"systems-programming:"* ]]
}
@test "all detection routes exist in both shared and Claude route tables" {
  for route in $(grep -oE 'add "[^"]+" [a-z-]+' "$ROOT/shared/scripts/detect-project.sh" | awk '{print $NF}' | sort -u); do
    grep -Fq "<!--route:$route-->" "$ROOT/shared/rules/routes.md"
    grep -Fq "<!--route:$route-->" "$ROOT/claude/CLAUDE.md"
  done
}
@test "custom provider homes are honoured without replacing a Codex override" {
  export CODEX_HOME="$HOME/custom-codex" CLAUDE_CONFIG_DIR="$HOME/custom-claude"
  export XDG_CONFIG_HOME="$HOME/custom-config" COPILOT_HOME="$HOME/custom-copilot"
  mkdir -p "$CODEX_HOME"
  echo override > "$CODEX_HOME/AGENTS.override.md"
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"takes precedence"* ]]
  [ "$(cat "$CODEX_HOME/AGENTS.override.md")" = override ]
  [ -L "$CODEX_HOME/AGENTS.md" ]
  [ -L "$CLAUDE_CONFIG_DIR/CLAUDE.md" ]
  [ -L "$XDG_CONFIG_HOME/opencode/AGENTS.md" ]
  [ -L "$COPILOT_HOME/copilot-instructions.md" ]
}
