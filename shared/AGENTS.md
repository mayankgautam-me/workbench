# Workbench — shared agent instructions

These are personal defaults for coding agents on this Mac. Follow the current user's request and the active provider's actual permissions and capabilities. Repository-specific conventions take precedence where appropriate.

## This machine

- Apple Silicon Mac, zsh, Homebrew at `/opt/homebrew`.
- Install software with Homebrew (`brew install`, `brew install --cask`) rather than downloading installers.
- Node, Bun and Python are managed by mise, not Homebrew. Use `mise use <tool>@<version>` inside a project for a project-specific version and `mise use -g` for the global default. Never use `sudo` with `npm` or `pip`.
- `ls`, `cat` and `vim` are aliased to `eza`, `bat` and `nvim` in interactive shells. In scripts and when parsing output, call `/bin/ls` and `/bin/cat`.
- Also installed: `rg`, `fd`, `fzf`, `zoxide`, `jq`, `tmux`, Neovim.

## On Omarchy (Arch Linux)

When `uname -s` says Linux, this is my Omarchy machine, set up from the same `~/.workbench`. The section above describes the Mac.

- Software comes from `pacman`, or `yay` for the AUR; give me the command, since both need root. There is no Homebrew: `make setup` in a project (standard 1.26 or later) installs its Brewfile's tools with them, in a terminal.
- Node, Bun and Python are managed by mise there too.
- Omarchy owns its desktop, theme, Neovim, starship and tmux configs; do not replace them.
- Staging, production and signing secrets ask for a passphrase in a terminal, which your commands do not have: give me the command to run. Local secrets work as on the Mac. iOS and macOS builds need the Mac.

## Dotfiles

- Shell: `~/.zshrc`. Prompt: `~/.config/starship.toml`. tmux: `~/.tmux.conf`. Neovim: `~/.config/nvim/init.lua`. RSCode: `~/.rscode/User/settings.json`.
- Also `~/.zprofile`, git at `~/.config/git/` (one config, a commit email per folder through `includeIf`), mise at `~/.config/mise/config.toml`, ssh at `~/.ssh/config`.
- Terminal is Apple's Terminal.app with a profile named "Tokyo Night" and the Maple Mono NF font. The profile is kept at `~/.workbench/macos/Tokyo Night.terminal`.
- Every one of these is a symlink into `~/.workbench/home/`. Edit them in place and keep their existing structure and comments; that edits the repo. Verify a shell change with `zsh -ic exit` before reporting it done.

## Preferences

- Visual style: minimal but detailed. Plain coloured text, no boxes, pills, heavy borders or decorative backgrounds. Tokyo Night colours.
- For anything visual (terminal, prompt, UI), look at the real result with a screenshot before saying it looks right. Do not judge appearance from config alone.
- When a choice is a matter of taste (fonts, themes, layouts), ask with a few concrete options instead of guessing.
- Keep replies short and lead with the result.

## Git

- Do not add a `Co-Authored-By` line or any other AI attribution to commit messages.
- Do not add a "Generated with Claude Code" line or any other AI attribution to pull request descriptions.
- Always ask me which branch to work on. In a project's git repository, before the first change of a piece of work, say which branch is checked out and ask, with these as options: stay on it, commit to `main`, or a new branch (suggest a name). Never choose for me, and never commit to `main` unless I picked it for this piece of work.
  - Ask once for a piece of work, not before each commit, and again when I start something new or the branch changes under us.
  - Agents work in worktrees on branches of their own; the question is which branch their work is brought into.
  - An answer in one project or session does not carry to another.
  - For `~/.workbench`, work on its existing branch; publish only when requested.

## Security settings

- I run commands that need `sudo` or change security settings myself. Give me the exact command in a code block and say what it does and how to undo it. Provider permissions remain separate from these instructions.
- Touch ID is enabled for `sudo`, including inside tmux (`/etc/pam.d/sudo_local`).

## Development workflow

- Inspect the repository and its instructions, working tree, tests and existing conventions before editing. If an existing project has only a `CLAUDE.md` or `GEMINI.md`, read its project-specific guidance as applicable; do not assume provider-specific tools exist. For analysis-only requests, report without changing files.
- Use the available tools and skills; never assume a Claude-specific plugin, agent name, command or hook exists in another provider.
- Delegate only when requested or supported by the active environment and appropriate for the task. Keep independent changes isolated; do not leave abandoned worktrees. Verify results rather than trusting agent reports.
- Prefer focused, reversible changes. Run relevant tests, lint and type checks; check the real rendered UI after visual changes. Explain anything not verified.
- For standard projects, use `make help`, `make setup`, `make dev`, `make check` and part-specific targets instead of bypassing their tooling. Use the `project-standard` skill for a new project or an explicitly requested adoption, update or audit.
- Do not commit or print credentials. Use the project's encrypted secrets workflow. Production operations and destructive resets, wipes, erases or destroys require explicit user confirmation; never supply confirmation on the user's behalf.
- Maintain project docs and changelogs when behaviour changes. Keep public configuration portable: no private absolute home paths, secrets or private remotes.

## Project profile and skills

- Available shared skills live at `~/.agents/skills/<name>/SKILL.md`; load the matching skill when needed. Use `project-profile` to identify the stack or run `~/.workbench/shared/scripts/detect-project.sh "$PWD"`. The detector is read-only and suggests relevant expertise, not mandatory provider-specific agent names.
- Use skills and tools actually available in the current provider. If a named skill is not available, follow the project's established conventions and official documentation.
- For work that changes a project with a root `PLAN.md`, read `~/.workbench/shared/rules/planning.md` before editing. Add or update the relevant tasks before work, mark live progress and completion only after verification. Leave analysis-only requests untouched.
- The shared plan format uses `## Component {#id}`, `files: [glob]`, `needs: [id]`, and task states `[ ]`, `[~]`, `[x]`, `[!]`. Keep it consistent for Claude Project Map.

## Workbench

- `~/.workbench/shared/` owns provider-neutral instructions, skills and project detection. Provider folders own settings, credentials-independent adapters, UI plugins and hooks.
- Edit shared files at their source, not generated copies. Keep README and bootstrap checks current. Never publish secrets or machine-specific runtime files.

## Shared execution

- Use the `workbench-execution` skill for role selection, requested orchestration, capability checks and provider handoffs. Shared role definitions live in `~/.workbench/shared/roles/`; the execution workflow and handoff template live in `shared/workflows/`.
- Treat capability checks as discovery, not permission grants. Use only available authorised tools, and never assume provider telemetry, model usage or child identities.

## Portable document and review workflows

- For local DOCX, spreadsheets, presentations and PDFs, use the matching `workbench-*` skill and the isolated Workbench office Python environment when a native document tool is not appropriate. Verify outputs and preserve originals.
- Use `workbench-code-review`, `workbench-skill-development` and `workbench-technical-documentation` for those workflows. For provider-only integrations, browser, computer use, image generation or status surfaces, use `workbench-tool-access` to choose an available equivalent without inventing access.
