# The bare minimum for this Mac: the shell, git, runtimes manager, secrets and a few apps.
# Everything a project needs beyond this comes from that project's own `make setup`.
#   brew bundle --file ~/.workbench/Brewfile

# Shell
brew "zsh-autosuggestions"
brew "zsh-syntax-highlighting"
brew "fzf"
brew "fzf-tab"
brew "starship"
brew "eza"
brew "bat"
brew "vivid"
brew "zoxide"
brew "ripgrep"
brew "fd"
brew "jq"
brew "neovim"
brew "tmux"
brew "wget"   # some SDK installers download with it, the Zephyr SDK's among them
brew "pam-reattach"   # Touch ID for sudo inside tmux

# Git
brew "git"
brew "gh"
brew "git-lfs"

# Node, Python and other runtimes, per project
brew "mise"

# The encrypted secrets repo, enrolled once per Mac
brew "sops"
brew "age"
brew "age-plugin-se"

# This repo's own checks
brew "shellcheck"
brew "bats-core"

# Apps
tap "sozercan/repo"  # Kaset’s official tap
cask "font-maple-mono-nf"
cask "kicad"
cask "freecad"
cask "claude"   # the Claude app, where the mods in claude/mods are drawn
cask "claude-code@latest"   # Claude Code CLI, latest channel; conflicts with the claude-code cask
cask "codex"   # Codex CLI
cask "rscode"   # RSCode, a native VS Code; its settings are home/.rscode/User/settings.json
cask "google-chrome"   # the illustrate skill looks at the pages it builds with it
cask "sozercan/repo/kaset"
cask "segger-jlink"
cask "orbstack"   # Docker and Linux machines; adds its lines to home/.zprofile and home/.ssh/config
cask "domzilla-caffeine"   # Caffeine by Dominic Rodemer (net.domzilla.caffeine)

# App Store (signed in to the App Store first)
brew "mas"
mas "Xcode", id: 497799835
mas "Telegram", id: 747648890
mas "WhatsApp", id: 310633997
mas "CleanMyMac", id: 1339170533
mas "Grammarly for Safari", id: 1462114288
