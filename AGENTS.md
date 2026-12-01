# Workbench repository

This repository configures the user's Mac and local coding agents. Read the root README and the relevant component before changes.

- Shared instructions, project skills and detection live under `shared/`. Provider-specific settings, mods and hooks stay in their own directories. Use relative paths in tracked files.
- `zsh bootstrap.sh agents` installs shared provider links; `zsh bootstrap.sh agents --check` is read-only. Existing unrelated files are backed up, not deleted. Do not link credentials or entire provider homes.
- Keep the root PLAN.md and documentation current; test changes before reporting completion.
- Verify shared setup with `bats shared/tests`, Claude hooks with `bats claude/hooks/tests`, and project-standard with `bats shared/skills/project-standard/tests`.
- Do not publish changes unless requested; never commit secrets or private paths.
