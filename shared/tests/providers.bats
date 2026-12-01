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
@test "all common installed skills are discovered dynamically and shared" {
  mkdir -p "$HOME/.agents/skills/example" "$HOME/.agents/skills/.hidden" "$HOME/.agents/skills/collection/nested"
  printf '%s\n' example > "$HOME/.agents/skills/example/SKILL.md"
  touch "$HOME/.agents/skills/.hidden/SKILL.md" "$HOME/.agents/skills/collection/nested/SKILL.md"
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  owned=$(find "$ROOT/shared/skills" -mindepth 2 -maxdepth 2 -name SKILL.md | wc -l)
  [[ "$output" == *"Shared skills: $((owned+1))"* ]]
  for provider in .claude .gemini; do
    [ -L "$HOME/$provider/skills/example" ]
    [ ! -e "$HOME/$provider/skills/.hidden" ]
    [ ! -e "$HOME/$provider/skills/collection" ]
  done
  printf '%s\n' updated > "$HOME/.agents/skills/example/SKILL.md"
  [ "$(cat "$HOME/.claude/skills/example/SKILL.md")" = updated ]
  mkdir -p "$HOME/.agents/skills/another"
  echo another > "$HOME/.agents/skills/another/SKILL.md"
  run zsh "$ROOT/shared/scripts/link-providers.sh" --check
  [ "$status" -eq 1 ]
  [ ! -e "$HOME/.claude/skills/another" ]
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  [ -L "$HOME/.claude/skills/another" ]
}
@test "identical provider copies are backed up and consolidated" {
  mkdir -p "$HOME/.agents/skills/example" "$HOME/.claude/skills/example" "$HOME/.config/opencode/skills/example"
  echo same > "$HOME/.agents/skills/example/SKILL.md"
  cp "$HOME/.agents/skills/example/SKILL.md" "$HOME/.claude/skills/example/"
  cp "$HOME/.agents/skills/example/SKILL.md" "$HOME/.config/opencode/skills/example/"
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  [ -L "$HOME/.claude/skills/example" ]
  [ -L "$HOME/.config/opencode/skills/example" ]
  [ "$(cat "$HOME"/.workbench-backup/agents-*/.claude/skills/example/SKILL.md)" = same ]
}
@test "different provider skills and private collections are preserved and conflicts reported" {
  mkdir -p "$HOME/.agents/skills/example" "$HOME/.claude/skills/example" "$HOME/.claude/skills/synced/private"
  echo common > "$HOME/.agents/skills/example/SKILL.md"
  echo custom > "$HOME/.claude/skills/example/SKILL.md"
  echo private > "$HOME/.claude/skills/synced/private/SKILL.md"
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"skill conflict (kept unchanged)"* ]]
  [ "$(cat "$HOME/.claude/skills/example/SKILL.md")" = custom ]
  [ ! -e "$HOME/.agents/skills/private" ]
  [ ! -e "$HOME/.gemini/skills/private" ]
}
@test "common skill links to an existing provider directory never create symlink cycles" {
  mkdir -p "$HOME/.agents/skills" "$HOME/.claude/skills/example"
  echo example > "$HOME/.claude/skills/example/SKILL.md"
  ln -s "$HOME/.claude/skills/example" "$HOME/.agents/skills/example"
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  [ ! -L "$HOME/.claude/skills/example" ]
  [ "$(cat "$HOME/.agents/skills/example/SKILL.md")" = example ]
  [ "$(cat "$HOME/.gemini/skills/example/SKILL.md")" = example ]
}
@test "catalog installer installs missing selected skills once and links them" {
  mkdir -p "$HOME/bin"
  cat > "$HOME/bin/mise" <<'MOCK'
#!/bin/bash
printf '%s\n' "$*" >> "$HOME/install-calls"
while [ "$#" -gt 0 ] && [ "$1" != -s ]; do shift; done
shift
for name in "$@"; do
  mkdir -p "$HOME/.agents/skills/$name"
  printf 'name: %s\n' "$name" > "$HOME/.agents/skills/$name/SKILL.md"
done
MOCK
  chmod +x "$HOME/bin/mise"
  export PATH="$HOME/bin:$PATH"
  run zsh "$ROOT/shared/scripts/install-catalog.sh"
  [ "$status" -eq 0 ]
  while IFS= read -r item; do
    [[ -z "$item" || "$item" == \#* ]] && continue
    name="${item##*@}"
    [ -f "$HOME/.agents/skills/$name/SKILL.md" ]
    [ -L "$HOME/.claude/skills/$name" ]
    [ -L "$HOME/.gemini/skills/$name" ]
  done < "$ROOT/shared/skills.txt"
  before=$(wc -l < "$HOME/install-calls")
  run zsh "$ROOT/shared/scripts/install-catalog.sh"
  [ "$status" -eq 0 ]
  [ "$(wc -l < "$HOME/install-calls")" = "$before" ]
}

@test "Gemini discovers Orca-managed skills from the common directory without redundant links" {
  mkdir -p "$HOME/.agents/skills/orca-cli"
  echo orca > "$HOME/.agents/skills/orca-cli/SKILL.md"
  run zsh "$ROOT/shared/scripts/link-providers.sh"
  [ "$status" -eq 0 ]
  [ -L "$HOME/.claude/skills/orca-cli" ]
  [ ! -e "$HOME/.gemini/skills/orca-cli" ]
  run zsh "$ROOT/shared/scripts/link-providers.sh" --check
  [ "$status" -eq 0 ]
}
