# workbench

The one repository that sets up my Mac, and [Omarchy](#set-up-omarchy-arch-linux) beside it: the apps, the dotfiles, the macOS settings, the
terminal, my editor and my Claude Code setup. On a new or freshly formatted Mac, one clone and one command
bring it back; on this Mac, `bootstrap.sh check` says what has drifted.

It is one person's setup, published as it is used. Take the parts you want; the
[Claude Code part](claude/README.md), with its four mods for the Claude desktop app, is the one
most people will want.

## Set up a Mac

1. Sign in to the App Store.
2. Clone the repository to `~/.workbench`:

   ```bash
   git clone https://github.com/mayankgautam-me/workbench.git ~/.workbench
   ```

   If macOS prompts you to install the Command Line Tools to run Git, finish
   that installation and rerun the clone.
3. Run the guided setup **from Terminal.app**.
   Bootstrap installs Homebrew if it is missing; it may ask for your password.

   ```bash
   zsh ~/.workbench/bootstrap.sh all
   ```

   It asks its questions at the start: the folder for your repositories (default
   `~/Projects`), whether to enroll in the secrets repositories (have the offline
   recovery keys at hand), and whether to start. Then it runs in two parts.

   **With you**, in this order:

   | Step | What it needs from you |
   | --- | --- |
   | `tools` | Your password, for Homebrew. Installs only what the next steps use. |
   | `home`, `macos` | Nothing, or allowing Terminal to change an app's settings if macOS asks. |
   | `touch-id` | Your password once more; later prompts take a fingerprint. Prints how to undo it. |
   | `github` | Signing in, in the browser. |
   | `secrets-setup` | The recovery key of each owner this Mac is not enrolled with (input hidden) and Touch ID. Restores the personal SSH key with Touch ID; an existing key is kept. |
   | `apps-admin` | An approval for each cask that installs system files (J-Link, KiCad; downloaded while you sign in) and one for all the App Store apps. |

   **On its own**, with the Mac kept awake: `apps`, `claude`, `agents-office`, `execution`,
   `github-clone` and the complete check. Nothing in this part stops at a question or a
   password; what could not be installed is in the check's report. The App Store
   downloads (Xcode is large) are the last thing you approve, so you can leave after that.

   A step that fails does not stop the others. Repositories are cloned into `Personal/`,
   `Fabrolabs/`, `I2Sage/` or a folder named after the owner; matching checkouts are kept
   as they are, and incomplete clones stay flagged by the check until repaired. If this
   Mac's name is already registered in a secrets repository, as after reformatting it, the
   new enrollment gets a number (`MacBook-Pro-2`). Do not run this in a recorded agent terminal.

4. Log out and in again for keyboard and Dark mode settings if necessary.
   You can run the unified check at any time:

   ```bash
   zsh ~/.workbench/bootstrap.sh check
   ```

## Set up Omarchy (Arch Linux)

On a new Omarchy install, on an Apple Silicon Mac or a PC. First install git and zsh, as root:
`pacman -S --needed git zsh`. Then:

```bash
git clone https://github.com/mayankgautam-me/workbench.git ~/.workbench
zsh ~/.workbench/bootstrap.sh all
```

It asks for the folder of your repositories, then runs what needs you (`tools`, `home`, `github`,
`secrets-setup`, `apps`) and then the rest on its own (`claude`, `agents-office`, `execution`, `github-clone`, the check).

- **Packages** come from [linux/packages](linux/packages), the counterpart of the Brewfile: from the
  repositories with `pacman`, the rest from the AUR with `yay`, which shows each build script and
  asks. If `pacman` cannot find a file, update the system first (`omarchy update`).
- **Omarchy keeps its own** desktop, theme, Neovim, starship and tmux configs. On another Arch system
  those three are linked like the other dotfiles. The git config is replaced by this one; the old file
  goes to `~/.workbench-backup/`.
- **zsh** is installed and set up, but your login shell stays bash until you run
  `chsh -s /usr/bin/zsh` yourself (undo: `chsh -s /usr/bin/bash`).
- **RSCode extensions** are installed by hand: its Linux releases have no working command line. `apps`
  builds this repo's own and lists the ones to install in the app.
- **Secrets** work as on a Mac, with a passphrase in place of Touch ID: `secrets-setup` makes a key in
  `~/.config/project-standard/age/passphrase.age` and asks for its passphrase twice. Staging, production
  and signing secrets then ask for it, in a terminal; local ones do not. The key for local values is in the
  desktop keyring, which Omarchy leaves without a password, so use disk encryption. A project needs
  project-standard 1.24 or later for its own `make` commands to do this.
- **A project's own tools** come from its `make setup`, as on a Mac: from project-standard 1.26 it installs what the
  project's Brewfile names with `pacman` and `yay`. Run it in a terminal, since it asks for your password.
- **Not on Linux:** `apps-admin`, `macos` and `touch-id`. iOS and macOS apps still need a Mac to build.

Every step is safe to re-run. A file a link replaces is moved to `~/.workbench-backup/<time>/`
first, never deleted.

## The steps

| Command | What it does |
| --- | --- |
| `bootstrap.sh tools` | Installs Homebrew if needed and the few tools the sign-in steps use (gh, jq, mise, sops, age, mas and the Touch ID modules). |
| `bootstrap.sh apps-admin` | Installs the Brewfile's apps that ask for your password: casks with an installer or files in `/Library`, found from Homebrew's own data, then the App Store apps with one approval. |
| `bootstrap.sh apps` | Installs Homebrew if needed, then installs the [Brewfile](Brewfile): formulas, casks and App Store apps. A cask whose app is already in `/Applications` is adopted, not reinstalled. |
| `bootstrap.sh home` | Links every file in `home/` to the same place under `~`, moves a `~/.gitconfig` aside (git reads `~/.config/git/config`), and installs the mise runtimes. |
| `bootstrap.sh macos` | Applies [macos/defaults.sh](macos/defaults.sh) and imports the Tokyo Night Terminal profile. |
| `bootstrap.sh claude` | Links `claude/` into `~/.claude`, installs the Claude Code CLI with Homebrew (the `claude-code@latest` cask), then the missing skills and plugins. After verifying the Homebrew CLI, it backs up a legacy native-installer symlink if present; Claude settings and data are preserved. If a shared link or a catalog skill fails, it still links `~/.claude` and installs the plugins, then exits 1 at the end. |
| `bootstrap.sh github` | Authenticate GitHub and configure the Git credential helper. |
| `bootstrap.sh github-clone` | Choose a root and clone missing accessible own, organization and collaborator repositories; never overwrite or pull matching checkouts. |
| `bootstrap.sh touch-id [--check]` | Enable or verify Touch ID for sudo using Apple’s supported local PAM configuration, with `pam_reattach` before it so Touch ID also works inside tmux. Requires your confirmation and password when applying. |
| `bootstrap.sh secrets-setup` | Guided secrets enrollment, recovery-key recipient updates, doctor and optional SSH restore. |
| `bootstrap.sh agents` | Link common instructions and skills for Claude, Codex, OpenCode, Gemini and Copilot CLI; no provider configuration or credentials are modified. |
| `bootstrap.sh agents-skills` | Install missing portable third-party catalog skills into the common directory and share them. |
| `bootstrap.sh agents-office [--check]` | Install or validate the isolated office toolchain and portable provider-neutral document skills. |
| `bootstrap.sh execution [--check]` | Apply or inspect shared lifecycle observers and read-only MCP provider adapters. |
| `bootstrap.sh all` | Guided end-to-end setup: questions first, then the steps that need you, then the long ones on their own, then the check (see [Set up a Mac](#set-up-a-mac)). |
| `bootstrap.sh check` | Checks apps, links, macOS, runtimes, GitHub authentication and configured clones, shared skills and execution/office adapters, Claude/Codex, Touch ID and enrolled secrets. Exits 1 when something needs attention. Optional unconfigured steps are reported as notes. Links and agent adapters are always checked against `~/.workbench` (or `$WORKBENCH_LIVE`), so `check` run from another clone, such as an agent's worktree, still reports this Mac. |
| `bootstrap.sh lock` | Rewrites `claude/versions.lock` from the installed skills and plugins. It refuses to write an empty lock file. |

`bootstrap.sh home` and `bootstrap.sh claude` (and so `all`) also turn on the repository's
commit guard (`.githooks/pre-commit`), which refuses a commit that adds your absolute home path.

## Shared agent setup

Run `zsh ~/.workbench/bootstrap.sh agents` to link the same instructions and skills for supported coding tools. Edit [shared/AGENTS.md](shared/AGENTS.md) once, and all the links see the change. Every portable skill installed in `~/.agents/skills/` is also discovered and shared automatically when the command runs. New standard projects get a root `AGENTS.md` plus a Claude-compatible link. Claude retains its own hooks, routes, permissions and mods; Codex and other providers retain their own settings. See [shared/README.md](shared/README.md) for adapter details, verification and adding other providers.

## Restore access to encrypted secrets

Bootstrap can manage an owner's private `<owner>/secrets` repo without a
project checkout. Set up Touch ID and authenticate Git to GitHub first.
Secrets commands target `fabrolabs-innovations`, `i2sage-technologies`, and
`mayankgautam-me` by default. Prefix any command with `OWNER=<github-owner>`
to target one repo. For example, `OWNER=mayankgautam-me zsh ~/.workbench/bootstrap.sh secrets-doctor`.

The guided setup first checks whether both local identities are already registered and covered by the committed encrypted files. Only owners needing setup or recipient updates prompt for enrollment or recovery. It does not decrypt any secret during detection. For manual setup on a fresh Mac, use a hostname label distinct from the old enrollment:

```zsh
zsh ~/.workbench/bootstrap.sh secrets-enroll --host NEW_HOST
zsh ~/.workbench/bootstrap.sh secrets-add-machine NEW_HOST --recovery-key
zsh ~/.workbench/bootstrap.sh secrets-doctor
```

The second command prompts for each repo’s offline age private key with input hidden.
An already-enrolled Mac can run the same command without `--recovery-key`.
Check that the enrollment and recipient update commits reached GitHub, then
verify that the fresh Mac can decrypt secrets normally.

| Command | What it does |
| --- | --- |
| `secrets-enroll [--host HOST]` | Clones the owner's repo if needed and publishes this Mac's public recipients. Defaults to the local hostname. |
| `secrets-add-machine HOST [--recovery-key]` | Updates existing encrypted files for a registered host. |
| `secrets-remove-machine HOST [--recovery-key]` | Removes a host's public recipients and updates the encrypted files. Old ciphertext stays in Git history. |
| `secrets-recovery [--force]` | Creates a new offline recovery key and displays its private half once. Each owner gets a separate new key. Set `OWNER` to replace only one repo’s key with `--force`. |
| `secrets-sync` | Attempts to fast-forward the local secrets checkout. |
| `secrets-list` | Lists encrypted files, stored variable names, and age recipient coverage across local secrets repos. Reads committed metadata without decrypting. |
| `secrets-doctor` | Checks dependencies, local identities, and the owner's checkout and recipient files. |

Run `zsh ~/.workbench/bootstrap.sh secrets-list` to inventory the three local
secrets checkouts, or a single checkout with `OWNER`. It reads their committed `HEAD` revisions.
Each age recipient is a public key. Its matching private key opens files
encrypted to it. The inventory labels recipients by where the private key
lives: the Mac's Touch ID–protected Secure Enclave (a passphrase-protected file on Linux), its development key,
your offline recovery copy, or a project's GitHub Actions secrets.
Labels that share a public key are grouped, and the file counts show which
registered recipients are used.

For this Workbench setup, restore the personal SSH key after the
`mayankgautam-me/secrets` checkout is available:

```zsh
zsh ~/.workbench/bootstrap.sh secrets-restore-ssh
```

On an enrolled Mac, approve Touch ID; otherwise enter the offline age recovery key at the
hidden prompt. The command restores
`~/.ssh/id_ed25519` with mode `600` and refuses to overwrite an existing key.

`bootstrap.sh all` offers secrets setup interactively; these explicit commands remain available. Project
Makefiles still handle project-specific secrets and CI keys.

## What is in it

**Apps.** The bare minimum: the shell and its tools, git, mise, the tools for the encrypted
secrets repo, and a few apps. Everything a project needs beyond that comes from the project's
own `make setup` ([project standard](shared/skills/project-standard/SKILL.md)). Nothing is
uninstalled; `check` lists what is installed but not in the Brewfile. Kaset comes from its
developer's `sozercan/repo` tap. RSCode (a native VS Code) comes from Homebrew's `rscode` cask; `apps` also installs its five Open VSX extensions, Claude Code, the GitHub themes (dark and light), the Symbols file icons, Git Graph and Media Preview (images, audio and video, which RSCode does not open by itself), and builds this repo's own, [`claude/rscode-panels`](claude/rscode-panels/README.md): the project map as an editor tab, the usage figures in the status bar, a button for a new Claude session in a tab, a colour of its own for each project's window, and a Projects tab that every empty window opens with (`bootstrap.sh rscode` does only that).

**Dotfiles** (`home/`): zsh (`.zshrc`, `.zprofile`), tmux, starship, Neovim, RSCode (files left, code and Claude sessions as tabs, GitHub Dark or Light with macOS, in Maple Mono NF), mise's global
runtimes (Node, Bun and Python), the ssh config (never keys), and git: one config with a commit email per folder,
through `includeIf` for `~/Projects/Fabrolabs/` and `~/Projects/I2Sage/`.

**macOS** (`macos/`): The current native desktop setup is reproduced by
`bootstrap.sh macos` and checked by `bootstrap.sh check`.

- **Dock:** compact 42 pt icons, instant auto-hide, fast animations, running indicators, minimized windows on their app icons, dimmed hidden apps, fixed size/position,
  editable app pins, and no recent-app section. Existing pinned apps and stacks are preserved when
  applying or checking preferences. To deliberately restore the saved pins and the Downloads folder (a grid, by name),
  run `bash ~/.workbench/macos/dock-layout.sh apply && killall Dock` (this replaces the custom layout,
  but never uninstalls apps or deletes files).
- **Windows:** separate display Spaces, native edge/top/Option-drag tiling without gaps, fixed Spaces
  ordering, grouped Mission Control windows and all four Hot Corners. Single-app mode stays off.
- **Finder:** List view with Name, Size, Kind and Date Added columns; sorted by Date Added, folders first,
  no grouping, extensions visible, hidden files hidden, path and tab bars but no status bar, full folder paths, no warning on emptying the Trash,
  tabs preferred, 225 pt sidebar, current-folder search, and faster SMB browsing. Existing
  folder-specific view overrides may still take precedence; the bootstrap does not delete `.DS_Store`.
- **Keyboard/trackpad:** fast key repeat, pointer speed 0.875, full keyboard navigation, tap to click off (press to click), three-finger drag off
  with three-finger swipes between pages and full-screen apps, four-finger Spaces/Mission Control gestures and spring-loaded folders. No autocorrect or smart
  quotes/dashes. Reduced animation delays and expanded save/print dialogs.
- **Screenshots:** PNG, clipboard destination, no shadows or floating thumbnails; file saves and
  recordings use `~/Pictures/Screenshots`. Press Control with the screenshot shortcut to explicitly
  copy to the clipboard.
- **Appearance:** Dark mode, purple accent, analog menu bar clock, plain-text TextEdit, Tokyo Night Terminal profile in Maple Mono NF.

The macOS step requires no administrator privileges and only manages the named preferences,
Finder default view dictionaries. Dock layout restoration is opt-in. It does not copy machine-specific preference
files, credentials, historical app data, or perform the previous uninstall/cleanup operations.
Some undocumented preferences may be ignored on different macOS releases; log out and back in
for display Spaces, keyboard/trackpad and SMB changes.

**Shared agents** (`shared/`): global instructions, project detection, project-standard and the optional
third-party skill catalog. **Claude Code** (`claude/`): specialised instructions, settings, hooks and four mods.
See [claude/README.md](claude/README.md).

## How the links work

`~/.zshrc` and the other dotfiles, and `~/.claude/CLAUDE.md`, `settings.json`, `mods`, `hooks`
and the two skills, are symlinks into this checkout, so an edit in either place is an edit
to the repository. When an app rewrites `~/.claude/settings.json` it may replace the link with a
plain file; `check` reports that, and `bootstrap.sh claude` copies that file's content into
`claude/settings.json` and links it again, so the change shows up in `git diff` to keep or drop.

One part of what apps write there belongs to one Mac and is never committed: the `local-mods`
marketplace with its home path (`bootstrap.sh claude` registers it). A git clean filter,
[claude/settings-filter.jq](claude/settings-filter.jq), named in `.gitattributes` and turned on by
`bootstrap.sh`, drops it when git reads the file, so it never shows in `git diff` or reaches a commit. `bats claude/tests` tests it.

## Layout

```
bootstrap.sh       the steps above
Brewfile           formulas, casks, App Store apps
home/              mirrors ~ ; every file is linked into place, on a Mac and on Linux
linux/             packages (the Brewfile's counterpart) and home/ (dotfiles for Linux only)
macos/             home/ (dotfiles for a Mac only), defaults.sh, Finder view defaults, Dock layout and the Terminal profile
shared/            common instructions, project skills, routes, adapters and tests
claude/            Claude-specific adapter, settings and its clean filter, hooks and mods; legacy skill links
.gitattributes     names the clean filter for claude/settings.json
.claude/CLAUDE.md  guide to this repository for Claude, loaded when working in ~/.workbench
.githooks/         the commit guard
PLAN.md            components and tasks, drawn by the project map
docs/              the design of this repository
LICENSE            GNU General Public License, version 3
```

## Licence

Copyright (C) 2026 Mayank Gautam

This program is free software: you can redistribute it and/or modify it under the terms of the
GNU General Public License, version 3, as published by the Free Software Foundation. It is
distributed in the hope that it will be useful, but without any warranty; see the
[LICENSE](LICENSE) file for the full text.
