#!/bin/zsh
# Sets up this Mac, or a new one, from the workbench repo.
#
#   git clone https://github.com/mayankgautam-me/workbench.git ~/.workbench
#   zsh ~/.workbench/bootstrap.sh all
#
#   all      apps, home, macos and claude, in that order
#   apps     install Homebrew if missing, then install the Brewfile
#   home     link home/ into ~, then install the mise runtimes
#   macos    macOS settings and the Terminal profile
#   claude   link claude/ into ~/.claude, install the Claude Code CLI, skills and plugins
#   check    report what differs from the repo; exits 1 if anything does
#   lock     rewrite claude/versions.lock from what is installed
#
#   secrets-enroll OWNER [--host HOST]
#   secrets-add-machine OWNER HOST [--recovery-key]
#   secrets-remove-machine OWNER HOST [--recovery-key]
#   secrets-recovery OWNER [--force]
#   secrets-sync OWNER
#   secrets-doctor OWNER
#   secrets-list
#
# OWNER is the GitHub owner of the private OWNER/secrets repository.
#
# The setup steps are safe to re-run. Whatever a link replaces is moved to ~/.workbench-backup/<time>/.
set -euo pipefail

repo="${0:A:h}"
claude_home="$HOME/.claude"
lock="$repo/claude/versions.lock"
backup="$HOME/.workbench-backup/$(date +%Y%m%d-%H%M%S)"
# Written when ~/.claude is linked, so a later plain settings.json is known to be an app's rewrite.
marker="$claude_home/.workbench-linked"

# What claude/ links into ~/.claude.
claude_links=(CLAUDE.md settings.json skills.txt versions.lock mods hooks
              skills/project-profile skills/project-standard)
# Files of the old ~/.claude repo (gitlab: claude-code-setup) that now live only in the workbench.
old_repo_files=(.git .gitignore README.md LICENSE PLAN.md bootstrap.sh docs .claude/CLAUDE.md)

say() { print -r -- "$*"; }
rel() { print -r -- "~/${1#$HOME/}"; }

# Moves PATH into the backup folder, keeping its place under ~.
stash() {
  local p=$1 dest="$backup/${1#$HOME/}"
  mkdir -p "${dest:h}"
  mv "$p" "$dest"
  say "  moved $(rel "$p") to $(rel "$dest")"
}

# link SRC DEST: makes DEST a symlink to SRC, stashing whatever was there.
link() {
  local src=$1 dest=$2
  [[ -L $dest && $(readlink "$dest") == "$src" ]] && return 0
  [[ -e $dest || -L $dest ]] && stash "$dest"
  mkdir -p "${dest:h}"
  ln -s "$src" "$dest"
  say "  linked $(rel "$dest")"
}

home_files() { (cd "$repo/home" && find . -type f ! -name .DS_Store | sed 's|^\./||' | sort); }

hooks_path() { git -C "$repo" config core.hooksPath .githooks; }

# One sorted line per skill, marketplace and enabled plugin. Neither installer can pin a
# commit, so this is how a Mac tells that upstream has moved since the lock was written.
versions() {
  {
    jq -r '.skills | to_entries[] | "skill \(.key) \(.value.skillFolderHash)"' \
      "$HOME/.agents/.skill-lock.json" 2>/dev/null
    git -C "$claude_home/plugins/marketplaces/claude-code-workflows" rev-parse HEAD 2>/dev/null \
      | sed 's/^/marketplace claude-code-workflows /'
    jq -r --slurpfile s "$claude_home/settings.json" '.plugins | to_entries[]
      | select(.key | endswith("@claude-code-workflows"))
      | select($s[0].enabledPlugins[.key] == true)
      | "plugin \(.key) \(.value[0].version)"' \
      "$claude_home/plugins/installed_plugins.json" 2>/dev/null
  } | LC_ALL=C sort
}

ensure_homebrew() {
  local brew_bin shellenv installer
  if command -v brew >/dev/null; then
    brew_bin=$(command -v brew)
  else
    if [[ $(uname -m) == arm64 ]]; then
      brew_bin=/opt/homebrew/bin/brew
    else
      brew_bin=/usr/local/bin/brew
    fi
    if [[ ! -x $brew_bin ]]; then
      say "  Installing Homebrew. Its installer may ask for your password."
      installer=$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh) || {
        say "  Could not download the Homebrew installer." >&2
        return 1
      }
      /bin/bash -c "$installer" || {
        say "  Homebrew installation failed." >&2
        return 1
      }
    fi
  fi
  if [[ ! -x $brew_bin ]]; then
    say "  Homebrew executable is missing at $brew_bin." >&2
    return 1
  fi
  shellenv=$("$brew_bin" shellenv zsh) || return 1
  eval "$shellenv"
}

step_apps() {
  say "apps"
  ensure_homebrew
  # A cask whose app is already in /Applications (installed by hand) is adopted, not reinstalled.
  local c
  for c in $(brew bundle list --cask --file "$repo/Brewfile"); do
    brew list --cask "$c" >/dev/null 2>&1 || brew install --cask --adopt "$c" || say "  failed: $c"
  done
  brew bundle install --no-upgrade --file "$repo/Brewfile" \
    || say "  some entries failed; App Store apps need you signed in to the App Store"
}

step_home() {
  say "home"
  local f
  for f in ${(f)"$(home_files)"}; do link "$repo/home/$f" "$HOME/$f"; done
  # Git reads ~/.config/git/config; a ~/.gitconfig would override it.
  [[ -f $HOME/.gitconfig && ! -L $HOME/.gitconfig ]] && stash "$HOME/.gitconfig"
  command -v mise >/dev/null && mise install --yes >/dev/null && say "  mise runtimes installed"
  return 0
}

step_macos() {
  say "macos"
  bash "$repo/macos/defaults.sh"
}

step_claude() {
  say "claude"
  mkdir -p "$claude_home"

  # Retire the old ~/.claude repo once: its files now live here.
  if [[ -d $claude_home/.git ]]; then
    local f
    for f in $old_repo_files; do
      [[ -e $claude_home/$f ]] && stash "$claude_home/$f"
    done
  fi

  # An app replaced the settings.json link with a file: keep its changes, then relink.
  local s="$claude_home/settings.json"
  if [[ -f $marker && -f $s && ! -L $s ]]; then
    cp "$s" "$repo/claude/settings.json"
    say "  settings.json had been replaced by a plain file; its content is now claude/settings.json"
    say "  (review it with: git -C $(rel "$repo") diff claude/settings.json)"
    rm "$s"
  fi

  local l
  for l in $claude_links; do link "$repo/claude/$l" "$claude_home/$l"; done
  print -r -- "$repo" > "$marker"

  # The Claude Code CLI, from Anthropic's installer (it updates itself).
  if ! command -v claude >/dev/null && [[ ! -x $HOME/.local/bin/claude ]]; then
    curl -fsSL https://claude.ai/install.sh | bash
  fi
  path=("$HOME/.local/bin" $path)

  # Third-party skills that are not installed yet.
  local sk
  grep -vE '^\s*(#|$)' "$repo/claude/skills.txt" | while read -r sk; do
    [[ -e $claude_home/skills/${sk##*@} ]] && continue
    say "  skill: $sk"
    mise exec node -- npx -y skills add "$sk" -g -y -a claude-code >/dev/null || say "  failed: $sk"
  done

  # Marketplaces, then every enabled plugin that is not installed. The mods' marketplace is the
  # ~/.claude/mods link, so its path is the same on every Mac and is not kept in settings.json.
  claude plugin marketplace list 2>/dev/null | grep -q claude-code-workflows \
    || claude plugin marketplace add wshobson/agents || true
  claude plugin marketplace list 2>/dev/null | grep -q local-mods \
    || claude plugin marketplace add "$claude_home/mods" || true
  local p installed
  installed=$(jq -r '.plugins | keys[]' "$claude_home/plugins/installed_plugins.json" 2>/dev/null || true)
  jq -r '.enabledPlugins | to_entries[] | select(.value) | .key' "$repo/claude/settings.json" \
    | grep -v '@builtin$' | while read -r p; do
    grep -qxF "$p" <<<"$installed" && continue
    say "  plugin: $p"
    claude plugin install "$p" >/dev/null || say "  failed: $p"
  done

  say "  To set up access to a secrets repo, run: zsh ~/.workbench/bootstrap.sh secrets-enroll OWNER"
}

step_check() {
  local issues=() out f l
  # Apps
  if command -v brew >/dev/null; then
    out=$(brew bundle check --no-upgrade --verbose --file "$repo/Brewfile" 2>/dev/null | grep '^→' || true)
    [[ -n $out ]] && issues+=("apps missing:"$'\n'"${out//→/ }")
    # What was installed on purpose (leaves and casks) but is not in the Brewfile.
    out=$(comm -23 <({ brew leaves; brew list --cask; } | LC_ALL=C sort) \
                   <({ brew bundle list --formula --file "$repo/Brewfile"; brew bundle list --cask --file "$repo/Brewfile"; } \
                      | sed 's|.*/||' | LC_ALL=C sort) | tr '\n' ' ')
    [[ -n $out ]] && say "note: installed but not in the Brewfile (kept; nothing is uninstalled): $out"
  else
    issues+=("Homebrew is not installed")
  fi
  # Links
  for f in ${(f)"$(home_files)"}; do
    [[ -L $HOME/$f && $(readlink "$HOME/$f") == "$repo/home/$f" ]] || issues+=("not linked: ~/$f")
  done
  [[ -e $HOME/.gitconfig ]] && issues+=("~/.gitconfig exists and overrides ~/.config/git/config")
  for l in $claude_links; do
    [[ -L $claude_home/$l && $(readlink "$claude_home/$l") == "$repo/claude/$l" ]] && continue
    if [[ $l == settings.json && -f $claude_home/$l ]]; then
      issues+=("~/.claude/settings.json was replaced by a plain file (an app wrote it); bootstrap.sh claude keeps its changes and relinks it")
    else
      issues+=("not linked: ~/.claude/$l")
    fi
  done
  # macOS
  out=$(bash "$repo/macos/defaults.sh" --check 2>&1) || issues+=("$out")
  # Claude
  command -v claude >/dev/null || [[ -x $HOME/.local/bin/claude ]] || issues+=("the claude CLI is missing")
  if [[ -f $lock ]]; then
    out=$(comm -23 "$lock" <(versions))
    [[ -n $out ]] && say "note: claude/versions.lock differs from what is installed (upstream moved, or an install failed):"$'\n'"$out"
  fi
  # Repo
  out=$(git -C "$repo" status --short)
  [[ -n $out ]] && say "note: uncommitted changes in $(rel "$repo"):"$'\n'"$out"
  [[ $(git -C "$repo" config core.hooksPath) == .githooks ]] || issues+=("the home-path commit guard is off: run bootstrap.sh")

  if (( ${#issues} )); then
    say "check: ${#issues} to fix"
    for f in $issues; do say "- $f"; done
    return 1
  fi
  say "check: clean"
}

usage() {
  sed -n '2,/^# The setup steps/{ /^# The setup steps/!p; }' "$repo/bootstrap.sh" | sed 's/^# \{0,1\}//'
}

step_secrets() {
  # Keep the recovery key local to this invocation and disable shell tracing before reading it.
  set +x
  local action=$1 owner=${2:-} recovery_key='' read_recovery=0
  local -a args=()
  local title
  if [[ ! $owner =~ '^[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?$' ]]; then
    say "Provide a GitHub owner, for example: bootstrap.sh secrets-doctor mayankgautam-me" >&2
    return 2
  fi
  shift 2
  case $action in
    enroll)
      if (( $# != 0 )) && { (( $# != 2 )) || [[ $1 != --host || -z $2 ]]; }; then
        say "Usage: bootstrap.sh secrets-enroll OWNER [--host HOST]" >&2
        return 2
      fi
      args=("$@")
      ;;
    add-machine|remove-machine)
      if (( $# < 1 || $# > 2 )) || [[ ! $1 =~ '^[A-Za-z0-9._-]+$' || $1 == -* ]] ||
         { (( $# == 2 )) && [[ $2 != --recovery-key ]]; }; then
        say "Usage: bootstrap.sh secrets-$action OWNER HOST [--recovery-key]" >&2
        return 2
      fi
      args=("$1")
      (( $# == 1 )) || read_recovery=1
      ;;
    recovery)
      if (( $# > 1 )) || { (( $# == 1 )) && [[ $1 != --force ]]; }; then
        say "Usage: bootstrap.sh secrets-recovery OWNER [--force]" >&2
        return 2
      fi
      args=("$@")
      ;;
    sync|doctor)
      if (( $# != 0 )); then
        say "Usage: bootstrap.sh secrets-$action OWNER" >&2
        return 2
      fi
      ;;
  esac

  case $action in
    enroll)         title='Register this Mac’s public keys' ;;
    add-machine)    title="Grant decryption access to $1" ;;
    remove-machine) title="Remove $1 from file recipient lists" ;;
    recovery)       title='Create a private offline recovery key' ;;
    sync)           title='Sync the local secrets checkout' ;;
    doctor)         title='Check the local secrets setup' ;;
  esac
  printf '\n%s\n  Repository: %s/secrets\n\n' "$title" "$owner" >&2

  if (( read_recovery )); then
    if ! IFS= read -rs 'recovery_key?Offline recovery key (input hidden): ' </dev/tty; then
      say "Enter the recovery key in an interactive terminal." >&2
      return 2
    fi
    print >&2
    if [[ $recovery_key != AGE-SECRET-KEY-1* ]]; then
      say "Expected a private age recovery key." >&2
      return 2
    fi
  fi

  PROJECT='' STD_OWNER_FROM=bootstrap GITHUB_OWNER="$owner" \
    SECRETS_DIR="$HOME/.secrets-$owner" SECRETS_REMOTE="https://github.com/$owner/secrets.git" \
    SOPS_AGE_KEY="$recovery_key" \
    bash "$repo/claude/skills/project-standard/templates/make/bin/secrets.sh" "$action" "${args[@]}"
}

recipient_label() {
  local label=$1 alias project
  local -a names=()
  for alias in ${(@s:,:)label}; do
    alias=${alias# }
    case $alias in
      recovery) names+=('Offline recovery key') ;;
      se/*) names+=("Touch ID on ${alias#se/}") ;;
      dev/*) names+=("Development Keychain on ${alias#dev/}") ;;
      ci/*-production)
        project=${alias#ci/}
        project=${project%-production}
        if [[ ", $label, " == *", ci/$project, "* ]]; then
          names+=("GitHub Actions for $project (shared staging and production key)")
        else
          names+=("GitHub Actions for $project (production key)")
        fi
        ;;
      ci/*)
        project=${alias#ci/}
        if [[ ", $label, " != *", ci/$project-production, "* ]]; then
          names+=("GitHub Actions for $project")
        fi
        ;;
      *) names+=("$alias") ;;
    esac
  done
  say "${(j: / :)names}"
}

step_secrets_list() {
  if (( $# != 0 )); then
    say "Usage: bootstrap.sh secrets-list" >&2
    return 2
  fi
  if ! command -v jq >/dev/null; then
    say "secrets-list needs jq. Install it with bootstrap.sh apps." >&2
    return 1
  fi

  local checkout owner revision tree file label key metadata kind entry project previous file_count
  local -a checkouts=() names recipients
  local -A registered counts unknown seen
  for checkout in "$HOME"/.secrets-*(N/); do
    [[ -e "$checkout/.git" ]] && checkouts+=("$checkout")
  done
  if (( ${#checkouts} == 0 )); then
    say "No local ~/.secrets-<owner> checkouts found." >&2
    return 1
  fi

  say "Secrets inventory — committed files only, no values decrypted"
  say "Each listed recipient is a public age key. The matching private key unlocks the file."

  for checkout in "${checkouts[@]}"; do
    revision=$(git -C "$checkout" rev-parse --verify HEAD) || return 1
    tree=$(git -C "$checkout" ls-tree -rz --name-only "$revision") || return 1
    registered=() counts=() unknown=()
    previous='' file_count=0

    for file in ${(0)tree}; do
      [[ $file == recipients/*.txt ]] || continue
      label=${file#recipients/}
      label=${label%.txt}
      metadata=$(git -C "$checkout" show "$revision:$file" |
        awk '/^age1[0-9a-z]+$/ { print }') || return 1
      for key in ${(f)metadata}; do
        registered[$key]="${registered[$key]:+${registered[$key]}, }$label"
      done
    done
    for key in ${(k)registered}; do
      registered[$key]=$(recipient_label "$registered[$key]")
    done

    owner=${checkout:t}
    printf '\n%s/secrets  ·  commit %s\n' "${owner#.secrets-}" "${revision[1,7]}"
    for file in ${(0)tree}; do
      [[ $file == *.sops ]] || continue
      names=() recipients=()
      if [[ $file == *.env.sops ]]; then
        metadata=$(git -C "$checkout" show "$revision:$file" | awk '
          /^sops_.*__map_recipient=age1[0-9a-z]+$/ { print "age", substr($0, index($0, "=") + 1) }
          /^[A-Za-z_][A-Za-z0-9_]*=ENC\[/ && !/^sops_/ { print "name", substr($0, 1, index($0, "=") - 1) }
        ') || return 1
      else
        metadata=$(git -C "$checkout" show "$revision:$file" | jq -r '
          .sops | (.age[]?, .key_groups[]?.age[]?) | .recipient
          | select(type == "string" and test("^age1[0-9a-z]+$")) | "age " + .
        ') || return 1
      fi

      seen=()
      while IFS=' ' read -r kind entry; do
        case $kind in
          name) names+=("$entry") ;;
          age)
            [[ -z ${seen[$entry]:-} ]] || continue
            seen[$entry]=1
            if [[ -z ${registered[$entry]:-} && -z ${unknown[$entry]:-} ]]; then
              unknown[$entry]="unregistered age recipient $(( ${#unknown} + 1 ))"
            fi
            recipients+=("${registered[$entry]:-${unknown[$entry]:-}}")
            counts[$entry]=$(( ${counts[$entry]:-0} + 1 ))
            ;;
        esac
      done <<< "$metadata"

      file_count=$((file_count + 1))
      project=${file%%/*}
      if [[ $file != */* ]]; then project='Repository root'; fi
      if [[ $project != "$previous" ]]; then
        printf '\n  %s\n' "$project"
        previous=$project
      fi
      printf '    %s\n' "${file#*/}"
      if (( ${#names} )); then
        say '      Stored variables:'
        printf '%s\n' "${(j:, :)names}" | fold -s -w 68 | sed 's/^/        /'
      elif [[ $file != *.env.sops ]]; then
        say '      Encrypted file asset'
      else
        say '      No stored variable names'
      fi
      say '      Can decrypt with:'
      if (( ${#recipients} )); then
        printf '        - %s\n' "${(@o)recipients}"
      else
        say '        No age recipients found in file metadata'
      fi
    done

    printf '\n  Recipient coverage (%d encrypted files)\n' "$file_count"
    for key in ${(k)registered}; do
      printf '    %3d  %s\n' "${counts[$key]:-0}" "$registered[$key]"
    done | sort -k1,1nr -k2
    for key in ${(ok)unknown}; do
      printf '    %3d  %s\n' "${counts[$key]}" "$unknown[$key]"
    done
  done
}

cmd="${1:-}"
case $cmd in
  all)    hooks_path; step_apps; step_home; step_macos; step_claude; say "done. Start a new Claude session, and log out and in for the keyboard settings." ;;
  apps)   step_apps ;;
  home)   hooks_path; step_home ;;
  macos)  step_macos ;;
  claude) hooks_path; step_claude ;;
  check)  step_check ;;
  lock)   versions > "$lock"; say "wrote $(rel "$lock") ($(wc -l < "$lock" | tr -d ' ') entries)" ;;
  secrets-enroll|secrets-add-machine|secrets-remove-machine|secrets-recovery|secrets-sync|secrets-doctor)
          shift; step_secrets "${cmd#secrets-}" "$@" ;;
  secrets-list) shift; step_secrets_list "$@" ;;
  help|-h|--help) usage ;;
  *)      usage; exit 2 ;;
esac
