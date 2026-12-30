#!/bin/zsh
# Sets up this computer, or a new one, from the workbench repo: a Mac, or Omarchy (Arch Linux).
#
#   git clone https://github.com/mayankgautam-me/workbench.git ~/.workbench
#   zsh ~/.workbench/bootstrap.sh all
#
#   all      guided fresh setup: everything that needs you first, then the rest alone, then check
#   tools    install Homebrew if missing, and the few tools the sign-in steps need
#   apps-admin  the Brewfile's apps that ask for your password: some casks and the App Store
#   apps     install Homebrew if missing, then install the Brewfile
#   home     link home/ into ~, then install the mise runtimes
#   macos    macOS settings and the Terminal profile
#   agents [--check]  link shared instructions and skills for compatible providers
#   agents-skills      install the portable third-party skill catalog and share it
#   agents-office [--check]  install/check portable document toolchain
#   execution [--check]  configure shared lifecycle/MCP adapters or report capabilities
#   rscode   build claude/rscode-panels and install it in RSCode (apps does it too)
#   claude   link claude/ into ~/.claude, install the Claude Code CLI, skills and plugins
#   github   authenticate GitHub and configure Git
#   github-clone  choose a folder and clone missing repositories by owner
#   touch-id [--check]  enable/check Touch ID for sudo
#   secrets-setup  guided enrollment, offline recovery and SSH restoration
#   check    report what differs from the repo; exits 1 if anything does
#   lock     rewrite claude/versions.lock from what is installed
#
#   secrets-enroll [--host HOST]
#   secrets-add-machine HOST [--recovery-key]
#   secrets-remove-machine HOST [--recovery-key]
#   secrets-recovery [--force]
#   secrets-sync
#   secrets-doctor
#   secrets-list
#   secrets-restore-ssh
#
# Secrets commands target Fabrolabs, I2Sage, and personal by default.
# Set OWNER=<github-owner> before the command to target one repository.
# secrets-restore-ssh uses only mayankgautam-me/secrets.
#
# On Linux, tools and apps install linux/packages with pacman and yay, and the secrets key is a file with a
# passphrase instead of Touch ID; apps-admin, macos and touch-id are for a Mac only.
#
# The setup steps are safe to re-run. Whatever a link replaces is moved to ~/.workbench-backup/<time>/.
set -euo pipefail

repo="${0:A:h}"
# The checkout the links point at. check compares links and adapters with it, so check run from
# another clone of this repo (an agent's worktree) reports this Mac, not that clone.
live="${WORKBENCH_LIVE:-$HOME/.workbench}"
[[ -f $live/bootstrap.sh ]] || live=$repo
# Darwin or Linux; the tests set it.
os="${WORKBENCH_OS:-$(uname -s)}"
on_mac() { [[ $os == Darwin ]]; }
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

# RSCode extensions, from Open VSX: installed by apps, looked at by check.
rscode_extensions=(anthropic.claude-code GitHub.github-vscode-theme miguelsolorio.symbols mhutchie.git-graph)
# VS Code's own image, audio and video viewer, which RSCode ships without. Open VSX has it but leaves
# it out of the gallery RSCode searches, so it is installed from its file, checked against this hash.
media_id=vscode.media-preview
media_version=1.95.3
media_sha256=09f250dbf15896e28fd6059319d1001eaf960fef827c61f8b0b5bc0016d40fa8

# This repo's own extension for it, built here: the mods' map and figures as RSCode panels.
panels_id=workbench.claude-panels
# Which sources the installed copy was built from, so check can tell when it is behind them.
panels_stamp="$HOME/.cache/workbench/rscode-panels.sha"

# Omarchy sets these up itself and themes them, so there they stay its own.
omarchy_keeps=(.config/nvim/init.lua .config/starship.toml .tmux.conf)
on_omarchy() { ! on_mac && [[ -d ${OMARCHY_PATH:-/usr/share/omarchy} ]]; }

# This computer's key for the secrets repos: a reference to the Secure Enclave, or on Linux a file that a
# passphrase protects with its public half in .pub. secrets.sh makes them.
if on_mac; then strong_key="$HOME/.config/project-standard/age/se.txt"; else strong_key="$HOME/.config/project-standard/age/passphrase.age"; fi
# The public halves of this computer's two keys; empty when there is none. Neither asks for anything.
strong_pub() {
  [[ -r $strong_key ]] || return 0
  if on_mac; then age-plugin-se recipients -i "$strong_key" 2>/dev/null || true
  else cat "$strong_key.pub" 2>/dev/null || true; fi
}
dev_key_stored() {
  if on_mac; then security find-generic-password -s project-standard-age-dev -a "${USER:-$(id -un)}" -w 2>/dev/null
  else secret-tool lookup service project-standard-age-dev account "${USER:-$(id -un)}" 2>/dev/null; fi
}
dev_pub_of() { dev_key_stored | age-keygen -y 2>/dev/null || true; }

# macOS has shasum; Arch has it outside PATH, and the coreutils ones print the same.
if on_mac; then sha1=(shasum) sha256=(shasum -a 256); else sha1=(sha1sum) sha256=(sha256sum); fi

say() { print -r -- "$*"; }
# `all` asks its questions once, at the start, and exports WORKBENCH_GUIDED=1: the steps then take
# that as the yes to their own questions. Run on its own, a step still asks.
confirm() {
  local answer
  [[ ${WORKBENCH_GUIDED:-} == 1 ]] && return 0
  [[ -t 0 ]] || return 1
  read -r "answer?$1 [y/N] " || return 1
  [[ ${answer:l} == y || ${answer:l} == yes ]]
}
refresh_path() {
  local bin
  for bin in /opt/homebrew/bin /usr/local/bin; do
    [[ -x $bin/brew ]] && { path=("$bin" "${bin:h}/sbin" $path); break; }
  done
  path=("$HOME/.local/bin" "$HOME/.local/share/mise/shims" $path)
  typeset -U path
  rehash
}
refresh_path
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
  [[ -L $dest && "${dest:A}" == "${src:A}" ]] && return 0
  [[ -e $dest || -L $dest ]] && stash "$dest"
  mkdir -p "${dest:h}"
  ln -s "$src" "$dest"
  say "  linked $(rel "$dest")"
}

# The files to link into ~, as paths in the repo: home/, then this system's own.
home_files() {
  local own=macos/home f
  on_mac || own=linux/home
  (cd "$repo" && find home "$own" -type f ! -name .DS_Store | LC_ALL=C sort) | while IFS= read -r f; do
    on_omarchy && (( ${omarchy_keeps[(Ie)${f#home/}]} )) && continue
    print -r -- "$f"
  done
}
# The place under ~ of one of them.
home_dest() { print -r -- "${1#*home/}"; }

# The home-path commit guard, and the clean filter that commits claude/settings.json without
# the local-mods path that `claude plugin marketplace add` writes into it: claude/settings-filter.jq.
hooks_path() {
  git -C "$repo" config core.hooksPath .githooks
  git -C "$repo" config filter.claude-settings.clean 'jq -f claude/settings-filter.jq'
}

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

# What the steps that need you use, so they can come before the long downloads.
setup_tools=(gh jq mise sops age age-plugin-se pam-reattach mas)

# --- Linux packages (linux/packages) ---

# As root directly when already root, else through sudo, which asks for your password.
as_root() { if (( EUID == 0 )); then "$@"; else sudo "$@"; fi; }
linux_packages() { sed -E 's/#.*//; s/[[:space:]]+$//; /^$/d' "$repo/linux/packages"; }
# missing_packages [LINE...]: the lines, all by default, that no installed package satisfies.
missing_packages() {
  local line name found
  local -a lines=("$@")
  (( $# )) || lines=(${(f)"$(linux_packages)"})
  for line in $lines; do
    found=0
    for name in ${(s:|:)line}; do
      pacman -T "$name" >/dev/null 2>&1 && { found=1; break; }
    done
    (( found )) || print -r -- "$line"
  done
}
# Installs the lines given: from the repositories in one go, then the rest from the AUR one by one.
install_packages() {
  local line name failed=0
  local -a from_repo=() from_aur=()
  command -v pacman >/dev/null || { say "  Only Arch systems such as Omarchy are supported: pacman is missing." >&2; return 1; }
  for line in $(missing_packages "$@"); do
    for name in ${(s:|:)line}; do
      pacman -Si "$name" >/dev/null 2>&1 && { from_repo+=("$name"); continue 2; }
    done
    from_aur+=("$line")
  done
  if (( ${#from_repo} )); then
    as_root pacman -S --needed --noconfirm -- $from_repo \
      || { say "  pacman failed; update the system first (omarchy update, or pacman -Syu), then run this again" >&2; failed=1; }
  fi
  for line in $from_aur; do
    # The AUR is anyone's build scripts, so yay shows each one and asks.
    if ! command -v yay >/dev/null; then
      say "  not in the repositories, and yay is missing for the AUR: $line"; failed=1; continue
    fi
    for name in ${(s:|:)line}; do
      yay -Si --aur "$name" >/dev/null 2>&1 || continue
      yay -S --needed --aur "$name" && continue 2
      break
    done
    say "  failed: $line"; failed=1
  done
  return $failed
}

step_tools() {
  say "tools"
  if ! on_mac; then install_packages git jq github-cli 'mise|mise-bin' sops age libsecret gnome-keyring; return; fi
  ensure_homebrew
  local f
  local -a missing=()
  for f in $setup_tools; do
    brew list --formula "$f" >/dev/null 2>&1 || missing+=("$f")
  done
  (( ${#missing} == 0 )) || brew install $missing
}

# The Brewfile's casks that write outside /Applications and so ask for your password: a pkg or
# installer, or files put in /Library (KiCad's demos).
admin_casks() {
  brew bundle list --cask --file "$repo/Brewfile" | grep -vx kaset | xargs brew info --json=v2 --cask \
    | jq -r '.casks[] | select(any(.artifacts[]; has("pkg") or has("installer")
        or (has("artifact") and any(.. | strings; test("^/(Library|usr|etc)/"))))) | .token'
}
missing_admin_casks() {
  local c
  for c in $(admin_casks); do brew list --cask "$c" >/dev/null 2>&1 || print -r -- "$c"; done
}
mas_ids() { sed -nE 's/^mas .*id: *([0-9]+).*/\1/p' "$repo/Brewfile"; }

# Downloads for apps-admin; `all` runs it in the background while you sign in.
step_apps_fetch() {
  local -a casks=($(missing_admin_casks))
  (( ${#casks} == 0 )) || brew fetch --cask $casks
}

step_apps_admin() {
  say "apps-admin"
  ensure_homebrew
  local c list failed=0
  for c in $(missing_admin_casks); do
    brew install --cask --adopt "$c" || { say "  failed: $c"; failed=1; }
  done
  # The App Store last: brew bundle hands mas every missing app at once, so it asks once, at the start.
  list=$(mktemp) || return 1
  grep '^mas ' "$repo/Brewfile" > "$list" || true
  if ! HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --no-upgrade --file "$list" >/dev/null 2>&1; then
    say "  App Store apps: approve the password or Touch ID prompt. Nothing after it needs you."
    brew bundle install --no-upgrade --file "$list" \
      || { say "  some App Store apps failed; sign in to the App Store, then run bootstrap.sh apps-admin"; failed=1; }
  fi
  rm -f "$list"
  return $failed
}

# RSCode's Linux releases leave out the file its command line runs, and then any `rscode --...` opens
# the editor and never answers.
rscode_cli() {
  command -v rscode >/dev/null || return 1
  on_mac || [[ -f ${RSCODE_APP:-/usr/lib/rscode/resources/app}/out/cli.js ]]
}

step_rscode_extensions() {
  command -v rscode >/dev/null || return 0
  if ! rscode_cli; then
    say "  RSCode has no command line here. Install these in its Extensions view: $rscode_extensions"
    step_rscode || say "  failed: RSCode extension $panels_id"
    return 0
  fi
  local installed c
  installed=$(rscode --list-extensions 2>/dev/null || true)
  for c in $rscode_extensions; do
    grep -qixF "$c" <<<"$installed" || rscode --install-extension "$c" || say "  failed: RSCode extension $c"
  done
  grep -qixF "$media_id" <<<"$installed" || install_media_preview || say "  failed: RSCode extension $media_id"
  step_rscode || say "  failed: RSCode extension $panels_id"
}

step_apps() {
  say "apps"
  if ! on_mac; then
    local result=0
    install_packages || result=1
    step_rscode_extensions
    return $result
  fi
  ensure_homebrew
  # Kaset lives in its developer’s tap. Trust only that requested cask on newer Homebrew.
  brew tap sozercan/repo
  if brew help trust >/dev/null 2>&1; then
    brew trust --cask sozercan/repo/kaset
  fi
  # In the part of `all` that runs alone nothing may stop at a password: apps-admin had its turn,
  # and check reports what it could not install.
  local -a skip=()
  if [[ ${WORKBENCH_UNATTENDED:-} == 1 ]]; then
    skip=($(missing_admin_casks))
    export HOMEBREW_BUNDLE_CASK_SKIP="$skip" HOMEBREW_BUNDLE_MAS_SKIP="${(j: :)${(f)$(mas_ids)}}"
  fi
  # A cask whose app is already in /Applications (installed by hand) is adopted, not reinstalled.
  local c
  for c in $(brew bundle list --cask --file "$repo/Brewfile"); do
    (( ${skip[(Ie)$c]} )) && continue
    [[ $c == kaset ]] && c=sozercan/repo/kaset
    brew list --cask "$c" >/dev/null 2>&1 || brew install --cask --adopt "$c" || say "  failed: $c"
  done
  step_rscode_extensions
  brew bundle install --no-upgrade --file "$repo/Brewfile" \
    || { say "  some entries failed; App Store apps need you signed in to the App Store"; return 1; }
}

install_media_preview() {
  local dir file result=1
  dir=$(mktemp -d) || return 1
  file="$dir/media-preview.vsix"
  if ! curl -fsSL -o "$file" "https://open-vsx.org/api/vscode/media-preview/$media_version/file/$media_id-$media_version.vsix"; then
    say "  could not download $media_id"
  elif [[ $($sha256 "$file" | cut -d' ' -f1) != "$media_sha256" ]]; then
    say "  $media_id does not match its recorded hash; not installed"
  elif rscode --install-extension "$file"; then
    result=0
  fi
  rm -rf "$dir"
  return $result
}

panels_hash() {
  (cd "$repo/claude" && find rscode-panels mods/*/hooks mods/*/types -type f ! -path '*/dist/*' ! -name .DS_Store | LC_ALL=C sort \
    | tr '\n' '\0' | xargs -0 $sha1 | $sha1 | cut -d' ' -f1)
}
step_rscode() {
  command -v rscode >/dev/null || { say "RSCode is not installed (bootstrap.sh apps)"; return 1; }
  bash "$repo/claude/rscode-panels/build.sh"
  if ! rscode_cli; then
    say "  In RSCode, run 'Extensions: Install from VSIX...' and pick $(rel "$repo/claude/rscode-panels/dist/workbench-panels.vsix")"
    return 0
  fi
  rscode --install-extension "$repo/claude/rscode-panels/dist/workbench-panels.vsix" --force
  mkdir -p "${panels_stamp:h}"
  panels_hash > "$panels_stamp"
  say "  In an open RSCode window, run 'Developer: Reload Window' to load it"
}

step_home() {
  say "home"
  local f
  for f in ${(f)"$(home_files)"}; do link "$repo/$f" "$HOME/$(home_dest "$f")"; done
  # Git reads ~/.config/git/config; a ~/.gitconfig would override it.
  [[ -f $HOME/.gitconfig && ! -L $HOME/.gitconfig ]] && stash "$HOME/.gitconfig"
  command -v mise >/dev/null || { say "mise is missing; run bootstrap.sh apps"; return 1; }
  mise install --yes >/dev/null
  say "  mise runtimes installed"
  if on_omarchy; then
    local -a kept=("~/"${^omarchy_keeps})
    say "  left as Omarchy has them: ${(j:, :)kept}"
  fi
  if ! on_mac && [[ ${SHELL:-} != */zsh ]]; then
    say "  To make zsh your shell, run this yourself, then log in again: chsh -s /usr/bin/zsh   (undo: chsh -s /usr/bin/bash)"
  fi
}

step_macos() {
  say "macos"
  bash "$repo/macos/defaults.sh"
}

step_agents() {
  zsh "$repo/shared/scripts/link-providers.sh" "${1:-apply}"
}

ensure_claude_cli() {
  if ! on_mac; then
    command -v claude >/dev/null || install_packages 'claude-code|claude-code-bin'
    rehash
    command -v claude >/dev/null || { say "  Claude CLI is missing"; return 1; }
    return 0
  fi
  ensure_homebrew
  if ! brew list --cask claude-code@latest >/dev/null 2>&1; then
    brew install --cask claude-code@latest
  fi
  local cli="$(brew --prefix)/bin/claude" legacy="$HOME/.local/bin/claude"
  [[ -x $cli ]] || { say "  Homebrew Claude CLI is missing: $cli"; return 1; }
  # The native installer places a versioned symlink ahead of Homebrew in PATH.
  # Back up only that known link after confirming the replacement works.
  "$cli" --version >/dev/null
  if [[ -L $legacy && "${legacy:A}" == "${HOME:A}/.local/share/claude/versions/"* ]]; then
    stash "$legacy"
  fi
  rehash
  if [[ "$(command -v claude || true)" != "$cli" ]]; then
    say "  Another Claude CLI shadows Homebrew; inspect: $(command -v claude || true)"
    return 1
  fi
}

step_claude() {
  say "claude"
  ensure_claude_cli
  # A conflict in the shared links or one failed catalog skill must not stop the rest of this
  # step: ~/.claude is still linked and plugins installed, and the step fails at the end.
  local -a problems=()
  step_agents || problems+=("shared links (bootstrap.sh agents --check)")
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

  # Install portable third-party skills once for every provider.
  zsh "$repo/shared/scripts/install-catalog.sh" || problems+=("third-party skill catalog (bootstrap.sh agents-skills)")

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

  on_mac && say "  To set up access to a secrets repo, run: zsh ~/.workbench/bootstrap.sh secrets-enroll OWNER"
  if (( ${#problems} )); then
    say "  claude: done, but these failed (see above): ${(j:; :)problems}"
    return 1
  fi
}

# Rewrite versions.lock, but never with nothing: jq missing or nothing installed yet (a fresh
# Mac) would otherwise empty the file.
step_lock() {
  local out
  out=$(versions) || true  # a missing source makes the pipeline fail; what was found still counts
  if [[ -z $out ]]; then
    print -u2 -r -- "lock: found no skills, marketplace or plugins (is jq installed, has 'bootstrap.sh claude' run?); $(rel "$lock") left as it is"
    return 1
  fi
  print -r -- "$out" > "$lock"
  say "wrote $(rel "$lock") ($(wc -l < "$lock" | tr -d ' ') entries)"
}

# Sets the caller's root.
ask_root() {
  local answer
  read -r "answer?Folder for your GitHub repositories [~/Projects]: " || return 1
  root=${answer:-$HOME/Projects}
  [[ $root == "~" || $root == "~/"* ]] && root="$HOME${root#\~}"
  return 0
}

# The questions of `all`, asked together before anything is installed.
setup_questions() {
  local root state="$HOME/.local/state/workbench/github-clones.json"
  if ! on_mac; then
    say "Everything that needs you comes first; the rest then runs on its own."
    say "  With you:  your password for pacman, GitHub in the browser, recovery keys and a passphrase for"
    say "             the secrets, then a look at each AUR build"
    say "  Alone:     Claude Code, agent tools, your repositories, the final check"
    say ""
    root=$(sed -nE 's/.*"root": *"([^"]+)".*/\1/p' "$state" 2>/dev/null) || root=''
    if [[ -z $root ]]; then ask_root || return 1; fi
    WORKBENCH_SECRETS=1
    if [[ ! -r $strong_key ]]; then
      confirm "Enroll this computer in your secrets repositories? It needs the offline recovery keys and pushes this computer's public keys to GitHub." \
        || WORKBENCH_SECRETS=0
    fi
    confirm "Start? This also clones your missing repositories into $root." || return 1
    export WORKBENCH_GUIDED=1 WORKBENCH_SECRETS WORKBENCH_CLONE_ROOT="$root"
    return 0
  fi
  say "Everything that needs you comes first; the long downloads then run on their own."
  say "  With you:  your password for Homebrew and Touch ID, GitHub in the browser, recovery keys,"
  say "             then one approval each for the apps that install system files and the App Store"
  say "  Alone:     the other apps, Claude Code, agent tools, your repositories, the final check"
  say "Sign in to the App Store before you start."
  say ""
  root=$(plutil -extract root raw -o - "$state" 2>/dev/null) || root=''
  if [[ -z $root ]]; then ask_root || return 1; fi
  WORKBENCH_SECRETS=1
  if [[ ! -r $strong_key ]]; then
    confirm "Enroll this Mac in your secrets repositories? It needs the offline recovery keys and pushes this Mac's public keys to GitHub." \
      || WORKBENCH_SECRETS=0
  fi
  confirm "Start? This also turns on Touch ID for sudo and clones your missing repositories into $root." || return 1
  export WORKBENCH_GUIDED=1 WORKBENCH_SECRETS WORKBENCH_CLONE_ROOT="$root"
}

step_all() {
  local stage fetch_pid='' started=$SECONDS
  local -a failed=()
  # What needs you, then what does not. Each part keeps the order its steps depend on: tools before
  # everything, Touch ID before the other password prompts, GitHub before secrets and clones,
  # ~/.claude linked before execution writes its hooks there.
  local -a attended=(tools home macos touch-id github secrets-setup apps-admin)
  local -a alone=(apps claude agents-office execution github-clone)
  if ! on_mac; then
    attended=(tools home github secrets-setup apps)
    alone=(claude agents-office execution github-clone)
  fi
  if [[ -t 0 ]]; then
    setup_questions || { say "Nothing was changed."; return 1; }
    # A computer that sleeps would stop the downloads.
    if on_mac; then
      caffeinate -i -w $$ &!
    elif command -v systemd-inhibit >/dev/null; then
      systemd-inhibit --what=idle:sleep --who=workbench --why="setting up" tail --pid=$$ -f /dev/null >/dev/null 2>&1 &!
    fi
  fi
  for stage in $attended $alone; do
    if [[ $stage == "$alone[1]" ]]; then
      export WORKBENCH_UNATTENDED=1 GIT_TERMINAL_PROMPT=0
      say ""
      say "Nothing more is needed from you: the rest runs on its own and ends with a check."
    fi
    say ""
    say "=== $stage ==="
    if [[ $stage == secrets-setup && ${WORKBENCH_SECRETS:-1} == 0 ]]; then
      say "Skipped as you chose; later: bootstrap.sh secrets-setup"
      continue
    fi
    if [[ $stage == secrets-setup || $stage == github-clone ]] && (( ${failed[(Ie)github]} )); then
      say "Skipped: GitHub authentication did not complete."
      failed+=("$stage")
      continue
    fi
    if [[ $stage == apps-admin && -n $fetch_pid ]]; then
      say "Waiting for the downloads started earlier..."
      wait $fetch_pid || true   # apps-admin downloads what is missing itself
    fi
    if ! zsh "$repo/bootstrap.sh" "$stage"; then failed+=("$stage"); fi
    refresh_path
    if [[ $stage == tools ]] && on_mac; then
      zsh "$repo/bootstrap.sh" apps-fetch </dev/null >/dev/null 2>&1 &
      fetch_pid=$!
    fi
  done
  say ""
  say "=== Final check ==="
  if ! zsh "$repo/bootstrap.sh" check; then failed+=(check); fi
  say "Took $(( (SECONDS - started) / 60 )) minutes."
  if (( ${#failed} )); then
    say "Setup needs attention: ${(j:, :)failed}. Rerun individual steps after fixing the issues."
    return 1
  fi
  if on_mac; then
    say "Setup complete. Log out and in for keyboard settings; start new agent sessions."
  else
    say "Setup complete. Start new agent sessions."
  fi
}
step_check() {
  local issues=() out f l
  # Apps
  if ! on_mac; then
    out=$(missing_packages) || true
    [[ -z $out ]] || issues+=("missing packages (bootstrap.sh apps): ${out//$'\n'/ }")
  elif command -v brew >/dev/null; then
    out=$(HOMEBREW_NO_AUTO_UPDATE=1 brew bundle check --no-upgrade --verbose --file "$repo/Brewfile" 2>&1) || issues+=("Brewfile: $out")
    # What was installed on purpose (leaves and casks) but is not in the Brewfile.
    out=$(comm -23 <({ brew leaves; brew list --cask; } | LC_ALL=C sort) \
                   <({ brew bundle list --formula --file "$repo/Brewfile"; brew bundle list --cask --file "$repo/Brewfile"; } \
                      | sed 's|.*/||' | LC_ALL=C sort) | tr '\n' ' ')
    [[ -n $out ]] && say "note: installed but not in the Brewfile (kept; nothing is uninstalled): $out"
  else
    issues+=("Homebrew is not installed")
  fi
  if ! rscode_cli; then
    command -v rscode >/dev/null && say "note: RSCode has no command line here, so its extensions are not checked"
  else
    out=$(rscode --list-extensions 2>/dev/null || true)
    for f in $rscode_extensions $media_id; do
      grep -qixF "$f" <<<"$out" || issues+=("RSCode extension missing: $f (bootstrap.sh apps)")
    done
    if ! grep -qixF "$panels_id" <<<"$out"; then
      issues+=("RSCode extension missing: $panels_id (bootstrap.sh rscode)")
    elif [[ ! -f $panels_stamp || $(<"$panels_stamp") != $(panels_hash) ]]; then
      issues+=("RSCode extension behind its sources: $panels_id (bootstrap.sh rscode)")
    fi
  fi
  # Links
  [[ ${repo:A} == ${live:A} ]] || say "note: run from $(rel "$repo"); links and adapters are checked against $(rel "$live")"
  for f in ${(f)"$(home_files)"}; do
    l=$HOME/$(home_dest "$f")
    [[ -L $l && $(readlink "$l") == "$live/$f" ]] || issues+=("not linked: $(rel "$l")")
  done
  [[ -e $HOME/.gitconfig ]] && issues+=("~/.gitconfig exists and overrides ~/.config/git/config")
  for l in $claude_links; do
    [[ -L $claude_home/$l && "${${:-$claude_home/$l}:A}" == "${${:-$live/claude/$l}:A}" ]] && continue
    if [[ $l == settings.json && -f $claude_home/$l ]]; then
      issues+=("~/.claude/settings.json was replaced by a plain file (an app wrote it); bootstrap.sh claude keeps its changes and relinks it")
    else
      issues+=("not linked: ~/.claude/$l")
    fi
  done
  # Shared agent links
  out=$(zsh "$live/shared/scripts/link-providers.sh" --check 2>&1) || issues+=("$out")
  # macOS
  if on_mac; then out=$(bash "$repo/macos/defaults.sh" --check 2>&1) || issues+=("$out"); fi
  # Claude
  if ! on_mac; then
    command -v claude >/dev/null || issues+=("Claude CLI missing: run bootstrap.sh claude")
  elif command -v brew >/dev/null && brew list --cask claude-code@latest >/dev/null 2>&1; then
    local brew_claude="$(brew --prefix)/bin/claude"
    [[ -x $brew_claude && "$(command -v claude || true)" == "$brew_claude" ]] || issues+=("Homebrew Claude CLI missing or shadowed: run bootstrap.sh claude")
  else
    issues+=("Claude Code Homebrew cask missing: run bootstrap.sh claude")
  fi
  if [[ -f $lock ]]; then
    out=$(comm -23 "$lock" <(versions))
    [[ -n $out ]] && say "note: claude/versions.lock differs from what is installed (upstream moved, or an install failed):"$'\n'"$out"
  fi
  local enabled installed
  installed=$(jq -r '.plugins | keys[]' "$claude_home/plugins/installed_plugins.json" 2>/dev/null || true)
  enabled=$(jq -r '.enabledPlugins | to_entries[] | select(.value) | .key | select(endswith("@builtin") | not)' "$repo/claude/settings.json")
  for l in ${(f)enabled}; do
    grep -qxF "$l" <<< "$installed" || issues+=("missing Claude plugin: $l")
  done
  # All additional setup components (checks never apply changes).
  local label owner
  for label in node bun python3 codex mise; do
    command -v "$label" >/dev/null || issues+=("missing tool: $label")
  done
  out=$(python3 "$repo/shared/scripts/github-setup.py" auth-check 2>&1) || issues+=("$out")
  out=$(python3 "$repo/shared/scripts/github-setup.py" clone-check 2>&1) || issues+=("$out")
  [[ -z $out ]] || say "$out"
  out=$(zsh "$repo/shared/office/install.sh" --check 2>&1) || issues+=("$out")
  out=$(python3 "$live/shared/scripts/execution.py" check 2>&1) || issues+=("$out")
  while IFS= read -r label; do
    [[ -z $label || $label == \#* ]] && continue
    [[ -f "$HOME/.agents/skills/${label##*@}/SKILL.md" ]] || issues+=("missing catalog skill: ${label##*@}")
  done < "$repo/shared/skills.txt"
  if on_mac; then out=$(bash "$repo/macos/touch-id.sh" --check 2>&1) || issues+=("$out"); fi
  for owner in fabrolabs-innovations i2sage-technologies mayankgautam-me; do
    if [[ -d "$HOME/.secrets-$owner/.git" ]]; then
      out=$(OWNER=$owner run_secrets doctor 2>&1) || issues+=("Secrets doctor ($owner): $out")
      [[ -r $strong_key ]] || issues+=("Secrets: this computer's key is missing ($(rel "$strong_key"))")
      dev_key_stored >/dev/null || issues+=("Secrets: development identity missing from the $(on_mac && say Keychain || say 'desktop keyring')")
    else
      say "note: secrets for $owner not enrolled"
    fi
  done
  [[ -f "$HOME/.ssh/id_ed25519" ]] || say "note: personal SSH key not restored"
  # Repo
  out=$(git -C "$repo" status --short)
  [[ -n $out ]] && say "note: uncommitted changes in $(rel "$repo"):"$'\n'"$out"
  [[ $(git -C "$repo" config core.hooksPath) == .githooks ]] || issues+=("the home-path commit guard is off: run bootstrap.sh")
  [[ -n $(git -C "$repo" config filter.claude-settings.clean) ]] || issues+=("the claude/settings.json clean filter is off: run bootstrap.sh claude")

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

run_secrets() {
  local action=$1 selected=${OWNER:-} positional='' owner overall=0 result
  local -a owners=(fabrolabs-innovations i2sage-technologies mayankgautam-me)
  shift

  # Keep the original positional OWNER forms alongside the environment override.
  case $action in
    add-machine|remove-machine)
      if (( $# >= 2 )) && [[ $1 != -* && $2 != -* ]]; then
        positional=$1
        shift
      fi
      ;;
    *)
      if (( $# )) && [[ $1 != -* ]]; then
        positional=$1
        shift
      fi
      ;;
  esac
  if [[ -n $positional ]]; then
    if [[ -n $selected && $selected != "$positional" ]]; then
      say "OWNER and the positional owner disagree." >&2
      return 2
    fi
    selected=$positional
  fi
  if [[ -n $selected ]]; then
    if [[ ! $selected =~ '^[A-Za-z0-9]([A-Za-z0-9-]{0,37}[A-Za-z0-9])?$' ]]; then
      say "OWNER must be a GitHub owner name." >&2
      return 2
    fi
    owners=("$selected")
  fi

  case $action in
    restore-ssh)
      if [[ -n $selected && $selected != mayankgautam-me ]]; then
        say "The SSH backup lives in mayankgautam-me/secrets." >&2
        return 2
      fi
      step_restore_ssh "$@"
      return $?
      ;;
    list)
      if (( $# != 0 )); then
        say "Usage: [OWNER=<github-owner>] bootstrap.sh secrets-list" >&2
        return 2
      fi
      if ! command -v jq >/dev/null; then
        say "secrets-list needs jq. Install it with bootstrap.sh apps." >&2
        return 1
      fi
      say "Secrets inventory — committed files only, no values decrypted"
      say "Each listed recipient is a public age key. The matching private key unlocks the file."
      ;;
  esac

  for owner in "${owners[@]}"; do
    result=0
    if [[ $action == list ]]; then
      step_secrets_list "$owner" || result=$?
    else
      step_secrets "$action" "$owner" "$@" || result=$?
    fi
    if (( result == 2 )); then return 2; fi
    if (( result != 0 )); then
      say "Failed: secrets-$action for $owner." >&2
      overall=1
    fi
  done
  return "$overall"
}

# Look only at committed public recipient metadata. Never decrypt a secret here.
# Match keys rather than machine names (a Mac may have been renamed).
secrets_registered_host() {
  local checkout=$1 se_pub=$2 dev_pub=$3 tree file host
  [[ -n $se_pub && -n $dev_pub && ! -L $checkout && -d $checkout/.git ]] || return 1
  tree=$(git -C "$checkout" ls-tree -rz --name-only HEAD -- recipients/se) || return 1
  for file in ${(0)tree}; do
    [[ $file == recipients/se/*.txt ]] || continue
    host=${file#recipients/se/}
    host=${host%.txt}
    [[ $host =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$' ]] || continue
    if [[ $(git -C "$checkout" show "HEAD:$file" 2>/dev/null) == "$se_pub" &&
          $(git -C "$checkout" show "HEAD:recipients/dev/$host.txt" 2>/dev/null) == "$dev_pub" ]]; then
      say "$host"
      return 0
    fi
  done
  return 1
}

secrets_recipient_coverage() {
  local checkout=$1 se_pub=$2 dev_pub=$3 tree file recipients
  tree=$(git -C "$checkout" ls-tree -rz --name-only HEAD) || return 1
  for file in ${(0)tree}; do
    [[ $file == */*.sops && $file != recipients/* ]] || continue
    if [[ $file == *.env.sops ]]; then
      recipients=$(git -C "$checkout" show "HEAD:$file" |
        awk '/^sops_.*__map_recipient=age1[0-9a-z]+$/ { print substr($0, index($0, "=") + 1) }') || return 1
    else
      recipients=$(git -C "$checkout" show "HEAD:$file" |
        jq -r '.sops | (.age[]?, .key_groups[]?.age[]?) | .recipient | select(type == "string")') || return 1
    fi
    grep -qxF "$se_pub" <<< "$recipients" || return 1
    if [[ $file == */common.env.sops || $file == */local.env.sops ]]; then
      grep -qxF "$dev_pub" <<< "$recipients" || return 1
    fi
  done
}

# free_host_label NAME OWNER...: NAME, or NAME-2, NAME-3... when a checkout already has it, as after
# reformatting this Mac. Clones what is missing, so one label fits every owner.
free_host_label() {
  local base=$1 label=$1 n=1 owner checkout taken
  shift
  for owner in "$@"; do
    checkout="$HOME/.secrets-$owner"
    [[ -e $checkout || -L $checkout ]] \
      || (umask 077; git clone --quiet "https://github.com/$owner/secrets.git" "$checkout") >&2 || true
  done
  while true; do
    taken=0
    for owner in "$@"; do
      checkout="$HOME/.secrets-$owner"
      [[ -e "$checkout/recipients/se/$label.txt" || -e "$checkout/recipients/dev/$label.txt" ]] && taken=1
    done
    (( taken )) || break
    n=$((n + 1)); label="$base-$n"
  done
  print -r -- "$label"
}

# The guided path never overwrites a hostname registered to another Mac.
# The existing commands remain available for deliberate manual maintenance.
step_secrets_setup() {
  set +x
  local host default_host owner checkout se_pub='' dev_pub='' branch remote failed=0 new_host='' registered
  local -a owners=(fabrolabs-innovations i2sage-technologies mayankgautam-me) pending=()
  se_pub=$(strong_pub)
  dev_pub=$(dev_pub_of)
  for owner in "${owners[@]}"; do
    checkout="$HOME/.secrets-$owner"
    if registered=$(secrets_registered_host "$checkout" "$se_pub" "$dev_pub"); then
      if secrets_recipient_coverage "$checkout" "$se_pub" "$dev_pub"; then
        say "  $owner: already enrolled ($registered), local recipient coverage verified"
        continue
      fi
      say "  $owner: already registered ($registered), recipient update needed"
    else
      say "  $owner: enrollment not verified locally"
    fi
    pending+=("$owner")
  done
  if (( ${#pending} == 0 )); then
    say "All secrets repositories are already enrolled. No recovery keys or enrollment needed."
  elif confirm "Set up or complete enrollment for ${#pending} remaining secrets repositories? This may require offline recovery keys and pushes changes to GitHub."; then
    for owner in "${pending[@]}"; do
      confirm "Set up $owner/secrets?" || continue
      checkout="$HOME/.secrets-$owner"
      if [[ ! -e $checkout && ! -L $checkout ]]; then
        if ! (umask 077; git clone --quiet "https://github.com/$owner/secrets.git" "$checkout"); then
          failed=1; continue
        fi
      fi
      if [[ -L $checkout || ! -d $checkout/.git ]] ||
         ! remote=$(git -C "$checkout" remote get-url origin) ||
         [[ $remote != "https://github.com/$owner/secrets.git" && $remote != "git@github.com:$owner/secrets.git" ]]; then
        say "Unexpected secrets checkout; refusing to modify $checkout."
        failed=1; continue
      fi
      if [[ -n $(git -C "$checkout" status --porcelain) ]] ||
         ! branch=$(git -C "$checkout" symbolic-ref --short HEAD) ||
         ! git -C "$checkout" pull --ff-only origin "$branch"; then
        say "Secrets checkout needs manual attention: $owner"
        failed=1; continue
      fi
      # Re-read identities and registration after syncing or enrolling another owner.
      se_pub=$(strong_pub)
      dev_pub=$(dev_pub_of)
      if registered=$(secrets_registered_host "$checkout" "$se_pub" "$dev_pub"); then
        host=$registered
        if secrets_recipient_coverage "$checkout" "$se_pub" "$dev_pub"; then
          say "  $owner: already enrolled after sync; no changes needed"
          continue
        fi
        confirm "Update file recipients for existing enrollment $host?" || continue
      else
        if [[ -z $new_host ]]; then
          default_host=$(scutil --get LocalHostName 2>/dev/null || hostname -s 2>/dev/null || uname -n)
          if [[ ${WORKBENCH_GUIDED:-} == 1 ]]; then
            new_host=$(free_host_label "$default_host" "${owners[@]}")
          else
            read -r "new_host?Unique machine label [$default_host]: "
            new_host=${new_host:-$default_host}
          fi
          [[ $new_host =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$' ]] || { say "Invalid machine label"; return 2; }
        fi
        host=$new_host
        if [[ -e "$checkout/recipients/se/$host.txt" || -e "$checkout/recipients/dev/$host.txt" ]]; then
          say "Machine label $host is already registered in $owner; choose a new label."
          failed=1; continue
        fi
        if ! zsh "$repo/bootstrap.sh" secrets-enroll "$owner" --host "$host"; then failed=1; continue; fi
      fi
      if ! zsh "$repo/bootstrap.sh" secrets-add-machine "$owner" "$host" --recovery-key; then failed=1; continue; fi
      if ! remote=$(git -C "$checkout" ls-remote origin "refs/heads/$branch") ||
         [[ ${remote%%$'\t'*} != $(git -C "$checkout" rev-parse HEAD) ]]; then
        say "Secrets changes for $owner are not verified on GitHub; check the push."
        failed=1
      fi
    done
  else
    say "Secrets enrollment skipped"
  fi
  zsh "$repo/bootstrap.sh" secrets-doctor || failed=1
  if [[ -e "$HOME/.ssh/id_ed25519" || -L "$HOME/.ssh/id_ed25519" ]]; then
    say "Existing personal SSH key kept."
  elif [[ -d "$HOME/.secrets-mayankgautam-me/.git" ]] && confirm "Restore your personal SSH key from the encrypted backup?"; then
    zsh "$repo/bootstrap.sh" secrets-restore-ssh || failed=1
  fi
  return "$failed"
}

step_secrets() {
  # Keep the recovery key local to this invocation and disable shell tracing before reading it.
  set +x
  local action=$1 owner=${2:-} recovery_key='' read_recovery=0
  local -a args=()
  local title
  shift 2
  case $action in
    enroll)
      if (( $# != 0 )) && { (( $# != 2 )) || [[ $1 != --host || -z $2 ]]; }; then
        say "Usage: bootstrap.sh secrets-enroll [--host HOST]" >&2
        return 2
      fi
      args=("$@")
      ;;
    add-machine|remove-machine)
      if (( $# < 1 || $# > 2 )) || [[ ! $1 =~ '^[A-Za-z0-9._-]+$' || $1 == -* ]] ||
         { (( $# == 2 )) && [[ $2 != --recovery-key ]]; }; then
        say "Usage: bootstrap.sh secrets-$action HOST [--recovery-key]" >&2
        return 2
      fi
      args=("$1")
      (( $# == 1 )) || read_recovery=1
      ;;
    recovery)
      if (( $# > 1 )) || { (( $# == 1 )) && [[ $1 != --force ]]; }; then
        say "Usage: bootstrap.sh secrets-recovery [--force]" >&2
        return 2
      fi
      args=("$@")
      ;;
    sync|doctor)
      if (( $# != 0 )); then
        say "Usage: bootstrap.sh secrets-$action" >&2
        return 2
      fi
      ;;
  esac

  case $action in
    enroll)         title="Register this computer's public keys" ;;
    add-machine)    title="Grant decryption access to $1" ;;
    remove-machine) title="Remove $1 from file recipient lists" ;;
    recovery)       title='Create a private offline recovery key' ;;
    sync)           title='Sync the local secrets checkout' ;;
    doctor)         title='Check the local secrets setup' ;;
  esac
  printf '\n%s\n  Repository: %s/secrets\n\n' "$title" "$owner" >&2

  if (( read_recovery )); then
    prompt_recovery_key || return $?
  fi

  PROJECT='' STD_OWNER_FROM=bootstrap GITHUB_OWNER="$owner" \
    SECRETS_DIR="$HOME/.secrets-$owner" SECRETS_REMOTE="https://github.com/$owner/secrets.git" \
    SOPS_AGE_KEY="$recovery_key" \
    bash "$repo/shared/skills/project-standard/templates/make/bin/secrets.sh" "$action" "${args[@]}"
}

# Sets the caller's local recovery_key without echoing the input.
prompt_recovery_key() {
  set +x
  if ! IFS= read -rs 'recovery_key?Offline recovery key (input hidden): ' </dev/tty; then
    say "Enter the recovery key in an interactive terminal." >&2
    return 2
  fi
  print >&2
  # -PQ- is the post-quantum kind, what age-keygen makes since age 1.3.
  if [[ $recovery_key != AGE-SECRET-KEY-(|PQ-)1* ]]; then
    say "Expected a private age recovery key." >&2
    return 2
  fi
}

step_restore_ssh() (
  set +x
  if (( $# != 0 )); then
    say "Usage: bootstrap.sh secrets-restore-ssh" >&2
    return 2
  fi

  local checkout="$HOME/.secrets-mayankgautam-me"
  local asset=personal-ssh/keys/id_ed25519.sops
  local ssh_dir="$HOME/.ssh" target="$HOME/.ssh/id_ed25519"
  local recovery_key='' own_key='' scratch sops_bin se_pub='' restored=0
  if [[ -e $target || -L $target ]]; then
    say "An SSH key already exists at $target. Restore stopped." >&2
    return 1
  fi
  if ! git -C "$checkout" cat-file -e "HEAD:$asset" 2>/dev/null; then
    say "SSH backup not found. Enroll in or sync the mayankgautam-me secrets repo first." >&2
    return 1
  fi
  sops_bin=$(command -v sops) || {
    say "SOPS is missing. Run bootstrap.sh apps first." >&2
    return 1
  }

  umask 077
  mkdir -p "$ssh_dir"
  chmod 700 "$ssh_dir"
  scratch=$(mktemp -d "$ssh_dir/.restore.XXXXXXXX") || return 1
  trap '/bin/rm -f "$scratch/key"; /bin/rmdir "$scratch"' EXIT
  # An enrolled computer opens the backup with its own key; the recovery key is for one that is not.
  if ! on_mac; then
    se_pub=$(strong_pub)
    if [[ -n $se_pub ]] && git -C "$checkout" show "HEAD:$asset" | grep -qF "\"$se_pub\""; then
      say "Type this computer's secrets passphrase to open the SSH backup."
      if own_key=$(age --decrypt "$strong_key") && git -C "$checkout" show "HEAD:$asset" |
        /usr/bin/env -i HOME="$scratch" XDG_CONFIG_HOME="$scratch" PATH=/usr/bin:/bin SOPS_AGE_KEY="$own_key" \
          "$sops_bin" decrypt --input-type binary --output-type binary /dev/stdin >"$scratch/key"; then
        restored=1
      else
        say "The passphrase did not open it; the recovery key can."
      fi
      unset own_key
    fi
  elif [[ -r $strong_key ]] && command -v age-plugin-se >/dev/null; then
    se_pub=$(strong_pub)
    if [[ -n $se_pub ]] && git -C "$checkout" show "HEAD:$asset" | grep -qF "\"$se_pub\""; then
      say "Approve Touch ID to open the SSH backup."
      if git -C "$checkout" show "HEAD:$asset" |
        /usr/bin/env -i HOME="$scratch" XDG_CONFIG_HOME="$scratch" PATH="${commands[age-plugin-se]:h}:/usr/bin:/bin" SOPS_AGE_KEY_FILE="$strong_key" \
          "$sops_bin" decrypt --input-type binary --output-type binary /dev/stdin >"$scratch/key"; then
        restored=1
      else
        say "Touch ID did not open it; the recovery key can."
      fi
    fi
  fi
  if (( ! restored )); then
    prompt_recovery_key || return $?
    if ! git -C "$checkout" show "HEAD:$asset" |
      /usr/bin/env -i HOME="$scratch" XDG_CONFIG_HOME="$scratch" PATH=/usr/bin:/bin SOPS_AGE_KEY="$recovery_key" \
        "$sops_bin" decrypt --input-type binary --output-type binary /dev/stdin >"$scratch/key"; then
      say "Could not decrypt the SSH backup. No key was installed." >&2
      return 1
    fi
    unset recovery_key
  fi
  chmod 600 "$scratch/key"
  # Neither ln follows a link that appeared at the target meanwhile, or replaces a file.
  if on_mac; then /bin/ln -h "$scratch/key" "$target"; else /bin/ln -T "$scratch/key" "$target"; fi || return 1
  say "Restored $target"
)

recipient_label() {
  local label=$1 alias project
  local -a names=()
  for alias in ${(@s:,:)label}; do
    alias=${alias# }
    case $alias in
      recovery) names+=('Offline recovery key') ;;
      se/*) names+=("Touch ID or passphrase on ${alias#se/}") ;;
      dev/*) names+=("Development key on ${alias#dev/}") ;;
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
  local owner=$1 checkout="$HOME/.secrets-$1"
  local revision tree file label key metadata kind entry project previous file_count
  local -a names recipients
  local -A registered counts unknown seen
  if [[ ! -e $checkout/.git ]]; then
    say "No local secrets checkout for $owner. Run OWNER=$owner bootstrap.sh secrets-enroll." >&2
    return 1
  fi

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

  printf '\n%s/secrets  ·  commit %s\n' "$owner" "${revision[1,7]}"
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
}

cmd="${1:-}"
if ! on_mac; then
  case $cmd in
    apps-fetch|apps-admin|macos|touch-id) print -u2 -r -- "$cmd is for a Mac only"; exit 1 ;;
  esac
fi
case $cmd in
  all)    step_all ;;
  github) python3 "$repo/shared/scripts/github-setup.py" auth ;;
  github-clone) python3 "$repo/shared/scripts/github-setup.py" clone ;;
  touch-id) shift; bash "$repo/macos/touch-id.sh" "$@" ;;
  secrets-setup) step_secrets_setup ;;
  tools)  step_tools ;;
  apps-fetch) step_apps_fetch ;;
  apps-admin) step_apps_admin ;;
  apps)   step_apps ;;
  rscode) step_rscode ;;
  home)   hooks_path; step_home ;;
  macos)  step_macos ;;
  agents) step_agents "${2:-apply}" ;;
  agents-skills) zsh "$repo/shared/scripts/install-catalog.sh" ;;
  agents-office) if [[ ${2:-} == --check ]]; then zsh "$repo/shared/office/install.sh" --check; else zsh "$repo/shared/office/install.sh" "${2:-apply}"; step_agents; fi ;;
  execution) if [[ ${2:-} == --check ]]; then python3 "$repo/shared/scripts/execution.py" check; elif [[ -z ${2:-} ]]; then step_agents; python3 "$repo/shared/scripts/execution.py" apply; else print -u2 "usage: bootstrap.sh execution [--check]"; exit 2; fi ;;
  claude) hooks_path; step_claude ;;
  check)  step_check ;;
  lock)   step_lock ;;
  secrets-enroll|secrets-add-machine|secrets-remove-machine|secrets-recovery|secrets-sync|secrets-doctor|secrets-list|secrets-restore-ssh)
          shift; run_secrets "${cmd#secrets-}" "$@" ;;
  help|-h|--help) usage ;;
  *)      usage; exit 2 ;;
esac
