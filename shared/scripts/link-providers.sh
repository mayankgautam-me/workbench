#!/bin/zsh
# Link only instructions and the two Workbench-owned skills. Never touch auth,
# provider settings, permissions, hooks, or unrelated skills.
set -euo pipefail
root="${0:A:h:h:h}"
mode=${1:-apply}
[[ $mode == apply || $mode == --check ]] || { print -u2 "usage: $0 [apply|--check]"; exit 2; }
backup="$HOME/.workbench-backup/agents-$(date +%Y%m%d-%H%M%S)-$$"
issues=0
ensure() {
  local src=$1 dest=$2
  [[ -e $src ]] || { print -u2 "missing source: $src"; return 1; }
  if [[ -L $dest && "${dest:A}" == "${src:A}" ]]; then
    return 0
  fi
  if [[ $mode == --check ]]; then
    print -r -- "not linked: $dest"
    issues=$((issues+1))
    return 0
  fi
  if [[ -e $dest || -L $dest ]]; then
    # Never replace an unrelated directory or symlink without a recoverable copy.
    local saved="$backup/${dest#$HOME/}"
    if [[ $dest != "$HOME/"* ]]; then
      print -u2 "Refusing to replace existing path outside HOME: $dest"
      return 1
    fi
    mkdir -p "${saved:h}"
    mv "$dest" "$saved"
    print -r -- "backed up: $dest -> $saved"
  fi
  mkdir -p "${dest:h}"
  ln -s "$src" "$dest"
  print -r -- "linked: $dest"
}
common="$root/shared/AGENTS.md"
codex_home="${CODEX_HOME:-$HOME/.codex}"
claude_home="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
opencode_home="${XDG_CONFIG_HOME:-$HOME/.config}/opencode"
copilot_home="${COPILOT_HOME:-$HOME/.copilot}"
ensure "$common" "$HOME/.agents/AGENTS.md"
ensure "$common" "$codex_home/AGENTS.md"
ensure "$root/claude/CLAUDE.md" "$claude_home/CLAUDE.md"
ensure "$common" "$opencode_home/AGENTS.md"
ensure "$common" "$HOME/.gemini/GEMINI.md"
ensure "$common" "$copilot_home/copilot-instructions.md"
for name in project-profile project-standard; do
  ensure "$root/shared/skills/$name" "$HOME/.agents/skills/$name"
  ensure "$root/shared/skills/$name" "$claude_home/skills/$name"
  ensure "$root/shared/skills/$name" "$HOME/.gemini/skills/$name"
done
# Codex's override takes priority; never remove a user's override.
if [[ -s $codex_home/AGENTS.override.md ]]; then
  print -u2 "note: $codex_home/AGENTS.override.md takes precedence over shared instructions"
fi
if (( issues )); then exit 1; fi
print -r -- "Shared agent setup: ${mode} complete"
