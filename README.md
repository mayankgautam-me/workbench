# workbench

The one repository that sets up my Mac: the apps, the dotfiles, the macOS settings, the
terminal, my Claude Code setup and Orca's preferences. On a new or freshly formatted Mac, one clone and one command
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

   The wizard installs apps (including GitHub CLI), links dotfiles,
   and applies macOS preferences. It then:
   - Signs in to GitHub using the browser if needed and configures Git credentials.
   - Offers to enable Touch ID for sudo using Apple's `sudo_local` file, after
     explicit confirmation. The script prints a rollback command.
   - Checks local committed enrollment and encrypted-file recipient metadata for
     each configured owner first. Skips already enrolled owners, including renamed
     Macs; otherwise offers enrollment or completion and asks for a unique machine
     label, hidden offline recovery keys, and optional SSH restoration. Existing
     SSH keys are kept. Do not run this in a recorded agent terminal.
   - Asks for a repository root (default `~/Projects`) and confirmation before
     cloning GitHub repositories into `Personal/`, `Fabrolabs/`, `I2Sage/`,
     or other owner-name folders. Existing matching checkouts are kept as-is. Clone errors identify the affected
     repository; incomplete clones remain flagged by the final check until repaired.
     Secrets repos and the already-cloned Workbench are excluded.
   - Installs shared agent tooling and Claude setup.
   - Runs the complete read-only check automatically, even if earlier steps fail.

4. Log out and in again for keyboard and Dark mode settings if necessary.
   You can run the unified check at any time:

   ```bash
   zsh ~/.workbench/bootstrap.sh check
   ```

Every step is safe to re-run. A file a link replaces is moved to `~/.workbench-backup/<time>/`
first, never deleted.

## The steps

| Command | What it does |
| --- | --- |
| `bootstrap.sh apps` | Installs Homebrew if needed, then installs the [Brewfile](Brewfile): formulas, casks and App Store apps. A cask whose app is already in `/Applications` is adopted, not reinstalled. |
| `bootstrap.sh home` | Links every file in `home/` to the same place under `~`, moves a `~/.gitconfig` aside (git reads `~/.config/git/config`), and installs the mise runtimes. |
| `bootstrap.sh macos` | Applies [macos/defaults.sh](macos/defaults.sh) and imports the Tokyo Night Terminal profile. |
| `bootstrap.sh claude` | Links `claude/` into `~/.claude`, installs the Claude Code CLI with Homebrew, then the missing skills and plugins. After verifying the Homebrew CLI, it backs up a legacy native-installer symlink if present; Claude settings and data are preserved. |
| `bootstrap.sh github` | Authenticate GitHub and configure the Git credential helper. |
| `bootstrap.sh github-clone` | Choose a root and clone missing accessible own, organization and collaborator repositories; never overwrite or pull matching checkouts. |
| `bootstrap.sh touch-id [--check]` | Enable or verify Touch ID for sudo using Apple’s supported local PAM configuration. Requires your confirmation and password when applying. |
| `bootstrap.sh secrets-setup` | Guided secrets enrollment, recovery-key recipient updates, doctor and optional SSH restore. |
| `bootstrap.sh agents` | Link common instructions and skills for Claude, Codex, OpenCode, Gemini and Copilot CLI; no provider configuration or credentials are modified. |
| `bootstrap.sh agents-skills` | Install missing portable third-party catalog skills into the common directory and share them. |
| `bootstrap.sh agents-office [--check]` | Install or validate the isolated office toolchain and portable provider-neutral document skills. |
| `bootstrap.sh execution [--check]` | Apply or inspect shared lifecycle observers and read-only MCP provider adapters. |
| `bootstrap.sh orca` | Installs Orca if needed and applies [orca/preferences.json](orca/preferences.json) with Orca closed. Run it from Terminal, not from an agent inside Orca. |
| `bootstrap.sh orca-preferences [--check]` | Applies only the Orca preset (Orca must be closed), or with `--check` only compares it with Orca's profile. |
| `bootstrap.sh all` | Guided end-to-end setup including GitHub, optional secrets and repository cloning, Touch ID, shared agents, Orca, and automatic final check. |
| `bootstrap.sh check` | Checks apps, links, macOS, runtimes, GitHub authentication and configured clones, shared skills and execution/office adapters, Claude/Codex, Orca's preset, Touch ID and enrolled secrets. Exits 1 when something needs attention. Optional unconfigured steps are reported as notes. |
| `bootstrap.sh lock` | Rewrites `claude/versions.lock` from the installed skills and plugins. |

`bootstrap.sh` also turns on the repository's commit guard (`.githooks/pre-commit`), which
refuses a commit that adds your absolute home path.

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
lives: the Mac's Touch ID–protected Secure Enclave, its development Keychain,
your offline recovery copy, or a project's GitHub Actions secrets.
Labels that share a public key are grouped, and the file counts show which
registered recipients are used.

For this Workbench setup, restore the personal SSH key after the
`mayankgautam-me/secrets` checkout is available:

```zsh
zsh ~/.workbench/bootstrap.sh secrets-restore-ssh
```

Enter the offline age recovery key at the hidden prompt. The command restores
`~/.ssh/id_ed25519` with mode `600` and refuses to overwrite an existing key.

`bootstrap.sh all` offers secrets setup interactively; these explicit commands remain available. Project
Makefiles still handle project-specific secrets and CI keys.

## What is in it

**Apps.** The bare minimum: the shell and its tools, git, mise, the tools for the encrypted
secrets repo, and a few apps. Everything a project needs beyond that comes from the project's
own `make setup` ([project standard](shared/skills/project-standard/SKILL.md)). Nothing is
uninstalled; `check` lists what is installed but not in the Brewfile. Kaset comes from its
developer's `sozercan/repo` tap, Orca from `stablyai/orca`.

**Dotfiles** (`home/`): zsh (`.zshrc`, `.zprofile`), tmux, starship, Neovim, mise's global
runtimes, the ssh config (never keys), and git: one config with a commit email per folder,
through `includeIf` for `~/Projects/Fabrolabs/` and `~/Projects/I2Sage/`.

**macOS** (`macos/`): The current native desktop setup is reproduced by
`bootstrap.sh macos` and checked by `bootstrap.sh check`.

- **Dock:** compact 42 pt icons, instant auto-hide, fast animations, running indicators, minimized windows on their app icons, dimmed hidden apps, fixed size/position,
  editable app pins, and no recent-app section. Existing pinned apps and stacks are preserved when
  applying or checking preferences. To deliberately restore the saved pins and Downloads stack,
  run `bash ~/.workbench/macos/dock-layout.sh apply && killall Dock` (this replaces the custom layout,
  but never uninstalls apps or deletes files).
- **Windows:** separate display Spaces, native edge/top/Option-drag tiling, margins, fixed Spaces
  ordering, grouped Mission Control windows and all four Hot Corners. Single-app mode stays off.
- **Finder:** List view with Name, Date Modified, Size and Kind columns; name sorting, folders first,
  no grouping, extensions visible, hidden files hidden, path/status/tab bars, full folder paths,
  tabs preferred, 225 pt sidebar, current-folder search, and faster SMB browsing. Existing
  folder-specific view overrides may still take precedence; the bootstrap does not delete `.DS_Store`.
- **Keyboard/trackpad:** fast key repeat, full keyboard navigation, tap to click, three-finger drag,
  four-finger Spaces/Mission Control gestures and spring-loaded folders. No autocorrect or smart
  quotes/dashes. Reduced animation delays and expanded save/print dialogs.
- **Screenshots:** PNG, clipboard destination, no shadows or floating thumbnails; file saves and
  recordings use `~/Pictures/Screenshots`. Press Control with the screenshot shortcut to explicitly
  copy to the clipboard.
- **Appearance:** Dark mode, plain-text TextEdit, Tokyo Night Terminal profile in Maple Mono NF.

The macOS step requires no administrator privileges and only manages the named preferences,
Finder default view dictionaries. Dock layout restoration is opt-in. It does not copy machine-specific preference
files, credentials, historical app data, or perform the previous uninstall/cleanup operations.
Some undocumented preferences may be ignored on different macOS releases; log out and back in
for display Spaces, keyboard/trackpad and SMB changes.

**Shared agents** (`shared/`): global instructions, project detection, project-standard and the optional
third-party skill catalog. **Claude Code** (`claude/`): specialised instructions, settings, hooks and four mods.
See [claude/README.md](claude/README.md).

**Orca** (`orca/`): `preferences.json` holds Orca's look, layout and behaviour: theme and fonts,
sidebars, workspace and agent lists, the status bar, diffs, native chat permissions and which
agents are turned off. It never holds accounts, projects, sessions or plugins. Orca has no import
command, so `apply-preferences.sh` waits for Orca to be closed, exports the profile with Orca's own
`orca profile state rollback --latest-json` (which archives the database), merges only these keys,
selects the edited copy with `--current-json`, and keeps a private copy in `~/.workbench-backup/`.
Orca imports it on its next start. To capture a change made in Orca's settings, update the value in
`preferences.json`; `bootstrap.sh check` reports any key that differs. Orca's own skills
(`orca-cli`, `orca-computer-use`) are installed by Orca into `~/.agents/skills` and linked for the
other agents by `bootstrap.sh agents`.

## How the links work

`~/.zshrc` and the other dotfiles, and `~/.claude/CLAUDE.md`, `settings.json`, `mods`, `hooks`
and the two skills, are symlinks into this checkout, so an edit in either place is an edit
to the repository. When an app rewrites `~/.claude/settings.json` it may replace the link with a
plain file; `check` reports that, and `bootstrap.sh claude` copies that file's content into
`claude/settings.json` and links it again, so the change shows up in `git diff` to keep or drop.

Some of what apps write there belongs to one Mac and is never committed: Orca's hooks and status
line (it adds them again on each Mac) and the `local-mods` marketplace with its home path
(`bootstrap.sh claude` registers it). A git clean filter, [claude/settings-filter.jq](claude/settings-filter.jq),
named in `.gitattributes` and turned on by `bootstrap.sh`, drops them when git reads the file, so
they never show in `git diff` or reach a commit. `bats claude/tests` tests it.

## Layout

```
bootstrap.sh       the steps above
Brewfile           formulas, casks, App Store apps
home/              mirrors ~ ; every file is linked into place
macos/             defaults.sh, Finder view defaults, Dock layout and the Terminal profile
shared/            common instructions, project skills, routes, adapters and tests
claude/            Claude-specific adapter, settings and its clean filter, hooks and mods; legacy skill links
orca/              Orca's preferences preset and the script that applies it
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
