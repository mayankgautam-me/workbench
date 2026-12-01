#!/bin/zsh
# Install exactly the selected portable third-party skills into the universal
# user skill directory, then create compatibility links for other providers.
set -euo pipefail
setopt extendedglob
root="${0:A:h:h:h}"
common="$HOME/.agents/skills"
typeset -A groups
while IFS= read -r item; do
  [[ -z $item || $item == \#* ]] && continue
  source="${item%@*}"
  skill="${item##*@}"
  [[ $source != $item && $source == */* && $skill == [a-zA-Z0-9-]## ]] || { print -u2 "Invalid catalog entry: $item"; exit 2; }
  [[ -f "$common/$skill/SKILL.md" ]] && continue
  groups[$source]="${groups[$source]:-} $skill"
done < "$root/shared/skills.txt"
failed=0
for source in ${(ok)groups}; do
  names=(${=groups[$source]})
  print -r -- "Installing $source: ${names[*]}"
  if ! mise exec node -- npx -y skills add "$source" -g -y -a codex -s "${names[@]}"; then
    print -u2 -r -- "Install failed: $source"
    failed=$((failed+1))
  fi
  for skill in "${names[@]}"; do
    if [[ ! -f "$common/$skill/SKILL.md" ]]; then
      print -u2 -r -- "Missing after install: $skill"
      failed=$((failed+1))
    fi
  done
done
zsh "$root/shared/scripts/link-providers.sh"
(( failed == 0 )) || exit 1
print -r -- "Third-party skill catalog installed"
