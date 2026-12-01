#!/bin/zsh
# Link instructions and all portable skills in the common user directory.
# Never touch auth, provider settings, permissions, hooks or app-owned skills.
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
# Workbench-owned skills are the canonical source for their respective names.
# Discover new skills automatically rather than maintaining a hard-coded list.
common_skills="$HOME/.agents/skills"
typeset -A managed
for dir in "$root"/shared/skills/*(N); do
  [[ -f "$dir/SKILL.md" ]] || continue
  name="${dir:t}"
  ensure "$dir" "$common_skills/$name"
  managed[$name]="$dir"
done
# Also expose portable user-installed skills from the shared Agent Skills directory.
# Never crawl plugin caches, private synced collections, trash or system skills.
for dir in "$common_skills"/*(N); do
  [[ -f "$dir/SKILL.md" ]] || continue
  name="${dir:t}"
  [[ -n ${managed[$name]:-} ]] || managed[$name]="$dir"
done

# Codex, OpenCode, Copilot CLI and Cursor discover the common directory directly.
# Claude and older Gemini versions need individual compatibility links.
# A provider-local skill with genuinely different content is not silently replaced.
# An identical standalone copy can be backed up and replaced by a live link.
link_skill() {
  local source=$1 dest=$2
  # A common skill may already point at a provider-owned directory. Do not
  # replace that directory with a link back to itself.
  if [[ -e $dest && "${dest:A}" == "${source:A}" ]]; then
    return 0
  fi
  if [[ -e $dest || -L $dest ]]; then
    if ! diff -qr "$source" "$dest" >/dev/null 2>&1; then
      print -u2 -r -- "skill conflict (kept unchanged): $dest"
      issues=$((issues+1))
      return 0
    fi
  fi
  ensure "$source" "$dest"
}
for name in ${(ok)managed}; do
  # Link through the common directory for newly installed shared skills; use
  # the repository directly in check mode if its common link is missing.
  dir="$common_skills/$name"
  [[ -f "$dir/SKILL.md" ]] || dir="${managed[$name]}"
  link_skill "$dir" "$claude_home/skills/$name"
  # Orca owns these links and removes Gemini-specific copies on its own sync.
  # Gemini discovers the original common directory, so avoid fighting that sync.
  case "$name" in
    orca-cli|orca-computer-use|orchestration) ;;
    *) link_skill "$dir" "$HOME/.gemini/skills/$name" ;;
  esac
  # These clients already read common_skills, so avoid duplicate registrations.
  # If they have a same-named local override, flag or consolidate it as well.
  for native in "$codex_home/skills" "$opencode_home/skills" "$copilot_home/skills" "$HOME/.cursor/skills"; do
    [[ -e "$native/$name" || -L "$native/$name" ]] || continue
    link_skill "$dir" "$native/$name"
  done
done
print -r -- "Shared skills: ${#managed}"
# Codex's override takes priority; never remove a user's override.
if [[ -s $codex_home/AGENTS.override.md ]]; then
  print -u2 "note: $codex_home/AGENTS.override.md takes precedence over shared instructions"
fi
if (( issues )); then exit 1; fi
print -r -- "Shared agent setup: ${mode} complete"
