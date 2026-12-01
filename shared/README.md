# Shared coding-agent setup

One source of truth for local providers on this Mac. The global guidance is
[AGENTS.md](AGENTS.md); [planning rules](rules/planning.md) describe the format
used by both Agent Pod and Claude Project Map. This is instructions and reusable
workflows, not a replacement for provider authorization or runtime settings.

## Install / verify

```zsh
zsh ~/.workbench/bootstrap.sh agents
zsh ~/.workbench/bootstrap.sh agents --check
```

The first command links only the managed files and skills. Existing conflicting
files are moved to a timestamped directory under `~/.workbench-backup/` before
replacement; unrelated files and skills, auth, accounts, configs, hooks and
Orca preferences are untouched. To undo an individual link, remove that symlink
and restore its backed-up file. Re-running is idempotent. Start a fresh agent
session after applying the links.

| Tool | Global instructions | Skills |
| --- | --- | --- |
| Claude Code | `~/.claude/CLAUDE.md` imports the shared files and retains Claude routes | `~/.claude/skills/` compatibility links |
| Codex | `~/.codex/AGENTS.md` | `~/.agents/skills/` |
| OpenCode | `~/.config/opencode/AGENTS.md` | `~/.agents/skills/` |
| Gemini CLI | `~/.gemini/GEMINI.md` | `~/.agents/skills/`, legacy Gemini links |
| GitHub Copilot CLI | `~/.copilot/copilot-instructions.md` | `~/.agents/skills/` |
| Cursor / other AGENTS.md readers | Project root `AGENTS.md`; use the app's global instruction facility if needed | Standard Agent Skills where supported |

The native user instruction locations follow the providers' documented conventions
([Claude](https://code.claude.com/docs/en/memory),
[Codex](https://developers.openai.com/codex/guides/agents-md),
[OpenCode](https://opencode.ai/docs/instructions/),
[Gemini](https://geminicli.com/docs/cli/gemini-md/),
[Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/add-custom-instructions)).
The installer honours CODEX_HOME, CLAUDE_CONFIG_DIR, XDG_CONFIG_HOME and COPILOT_HOME.
A Codex override file takes precedence and is deliberately preserved. Custom
harnesses or cloud agents may not read local home files; configure their instruction
mechanism to include the project AGENTS.md or the shared file.

## Workflows

- `project-profile`: read-only stack detection. Run
  `~/.workbench/shared/scripts/detect-project.sh "$PWD"`. Claude's existing
  SessionStart hook uses the same detector with its specialised route table.
- `project-standard`: project scaffolding, auditing, make targets, and project
  docs. New projects use a canonical AGENTS.md and a Claude compatibility
  symlink. Existing project instruction files are never overwritten.
- `skills.txt`: optional third-party catalog, not vendored or automatically
  downloaded by the shared link command. Claude's existing bootstrap still
  manages its marketplace dependencies. Provider-specific plugins, agent
  definitions and hooks are not portable and remain in their own adapters.

## Test

```zsh
bats shared/tests
bats claude/hooks/tests
bats shared/skills/project-standard/tests/scaffold.bats
```
