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

The first command links shared instructions and discovers every top-level skill
with a `SKILL.md` in `~/.agents/skills/`. The Workbench-owned skill directories
are also discovered automatically. Identical provider-local copies and replaced
instruction files are backed up under `~/.workbench-backup/`. Different
provider-local skills are preserved and reported as conflicts. System skills,
plugin caches, synced collections, hidden directories, auth, accounts, configs,
hooks and Orca preferences are untouched. To undo an individual link, remove that symlink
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

## Share additional skills

Install portable user skills into `~/.agents/skills/<name>/SKILL.md` (with their
supporting resources alongside). Then run `bootstrap.sh agents` again to
create compatibility links for Claude and Gemini. Codex, OpenCode, Copilot CLI
and Cursor discover this directory directly, so additional native links are
not needed. Gemini also discovers Orca-managed skills directly from the common directory; its redundant Orca links are not managed because Orca removes them during its own synchronization. If a provider has its own same-named skill, the check reports a
conflict instead of silently changing it. Tools required by a skill still need
to be available in the active provider.

Provider-owned built-ins, private synchronized skills and plugins remain local
to their own clients. The catalog in `skills.txt` lists selected third-party packages. The normal
sharing command does not fetch them. Install the catalog explicitly with
`zsh ~/.workbench/bootstrap.sh agents-skills`; it installs missing entries once
into the common directory, then links them for compatible providers. The command
reports unavailable packages without overwriting already installed skills. Six older Taste skills are pinned to their last compatible upstream tree because the repository consolidated them. The upstream security-audit workflow is excluded from automatic installation; use defensive source review and remediation guidance instead.

## Workflows

- `project-profile`: read-only stack detection. Run
  `~/.workbench/shared/scripts/detect-project.sh "$PWD"`. Claude's existing
  SessionStart hook uses the same detector with its specialised route table.
- `project-standard`: project scaffolding, auditing, make targets, and project
  docs. New projects use a canonical AGENTS.md and a Claude compatibility
  symlink. Existing project instruction files are never overwritten.
- `skills.txt`: portable third-party catalog, not vendored. Use `bootstrap.sh agents-skills`
  to restore it; Claude bootstrap also calls this installer before setting up its
  provider-specific marketplace dependencies. Provider-specific plugins, agent
  definitions and hooks are not portable and remain in their own adapters.

## Test

```zsh
bats shared/tests
bats claude/hooks/tests
bats shared/skills/project-standard/tests/scaffold.bats
```

## Shared execution layer

```zsh
zsh ~/.workbench/bootstrap.sh execution
zsh ~/.workbench/bootstrap.sh execution --check
python3 ~/.workbench/shared/scripts/execution.py handoff --dest ./HANDOFF.md
```

- **Roles:** developer, architect, reviewer, researcher and tester are plain Markdown under `roles/`. The portable `workbench-execution` skill and read-only MCP server can retrieve them. Roles are guidance, not automatic permission to launch a new agent.
- **Orchestration:** `workflows/orchestration.md` defines task boundaries, worktree isolation, dependencies, approval and verification using Orca's existing orchestration when requested. `HANDOFF.template.md` keeps transferable context separate from provider history.
- **Lifecycle:** small observe-only adapters append aggregate counts and last event timestamps to `~/.local/state/workbench/execution.json`. They do not retain raw hook payloads, prompt text, command arguments, tool outputs, paths or session IDs; they do not block or approve tool calls. Codex and Gemini SessionStart can supply read-only stack context. The private file is not tracked. Agent Pod reads only the bounded aggregate schema.
- **MCP:** one local stdio server named `workbench` exposes `capabilities`, `role` and `workflow`. It has no network connections, arbitrary filesystem or shell tools and no credential requirements. External servers and accounts remain provider-specific until explicitly configured.
- **Capabilities:** `capabilities.json` distinguishes common features from provider-dependent ones. The execution check reports installed CLIs and configured adapters; it does not grant permissions or claim runtime support for a missing CLI.

| Client | Lifecycle adapter | MCP adapter |
| --- | --- | --- |
| Claude | add observer groups to existing settings hooks | native user MCP registration |
| Codex | merge hooks.json; native trust review required | native user MCP registration |
| Gemini | merge settings.json hooks | settings.json stdio entry |
| OpenCode | compatible V1/V2 observer plugin (V2 config) | V2 local stdio entry |
| Copilot CLI | dedicated user-level hook file | user MCP config |

Native hook and MCP settings are merged without removing existing entries; JSON configuration changes are backed up privately. Existing same-name MCP configurations are not replaced. OpenCode JSONC or incompatible V1 configurations require review rather than overwriting. New clients must be installed and restarted before runtime verification; for Codex, review the new hooks via `/hooks` or Settings → Hooks. Do not bypass the user's hook trust, sandbox or approval settings.

Agent Pod's Overview shows an expandable **Execution activity** section with local host-wide observed event counts. These are not unique session counts or token/cost estimates; workspace-specific dependency and task progress remain in Project Map.

Sources: [Codex hooks](https://developers.openai.com/codex/hooks), [Claude hooks](https://code.claude.com/docs/en/hooks), [Gemini hooks](https://geminicli.com/docs/hooks/reference/), [OpenCode server plugins](https://opencode.ai/docs/build/plugins/server), and [Copilot CLI user hooks](https://docs.github.com/en/copilot/how-tos/copilot-cli/customize-copilot/use-hooks).

## Portable equivalents for provider-specific skills

Original Workbench-owned skills (not copies of Claude synchronized skills or Codex system plugins):

| Shared skill | Portable capability |
| --- | --- |
| `workbench-documents` | DOCX and local text document creation/editing |
| `workbench-spreadsheets` | XLSX and CSV formulas, tables and charts |
| `workbench-presentations` | Editable PPTX slides |
| `workbench-pdf` | PDF text, page operations and rendered previews |
| `workbench-code-review` | Read-only review and defensive remediation |
| `workbench-skill-development` | Portable skill authoring, validation and sharing |
| `workbench-technical-documentation` | README, architecture, ADRs, API docs and changelogs |
| `workbench-tool-access` | Choose available browser, desktop, cloud documents, image and native UI integrations |

The office toolchain uses pinned Python dependencies in a separate virtual environment
at `~/.local/share/workbench/office-venv`, independent of any provider or project runtime.

```zsh
zsh ~/.workbench/bootstrap.sh agents-office
zsh ~/.workbench/bootstrap.sh agents-office --check
```

Inspect an explicitly selected file or render a PDF page without modifying the source:

```sh
PY="$HOME/.local/share/workbench/office-venv/bin/python"
"$PY" "$HOME/.workbench/shared/office/office.py" inspect report.docx
"$PY" "$HOME/.workbench/shared/office/office.py" preview report.pdf --page 1 --output preview.png
```

The helper does not execute macros, call externally hosted tools or overwrite previews.
Spreadsheet formulas are not calculated by openpyxl, and Office layout fidelity requires
an available native renderer for visual verification. Remote/cloud sessions must install
the same toolchain on their execution host. Google Workspace, image generation, vendor
status lines and authenticated integrations still require their respective authorized
tools; Orca's browser and computer use remain the common local alternative.

Test with `bats shared/tests/office.bats` (runs in temporary folders using the local
environment).
