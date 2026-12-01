# Minimal Orca setup

`preferences.json` is the portable Workbench preset for the **actual Orca desktop app**. Agent Pod remains a separate plugin under `plugins/agent-pod/` (Overview, Compact, and the ported Claude Project Map).

## UI and navigation

- The left sidebar uses a subtle dark tint (`#18181b`, opacity 8%).
- Workspaces are grouped by repository and sorted by recent activity; project order stays manual. Compact worktree cards show status, unread state, and pull request context without the extra metadata row.
- Native agents use compact rows, status groups and a visible search field, with child agents and model labels hidden. All workspaces remain available; no repository or session is removed.
- Keep the central conversation/editor wide. The right sidebar is 380 px and closed by default for new workspaces; open files or Git when needed.
- Native chats retain new-message markers and turn diff summaries, but omit rich link previews. Preview tabs and most-recent tab switching reduce tab clutter.
- Diffs wrap long lines, collapse unchanged regions, and show a file tree for combined reviews. Git-ignored files are hidden in the explorer.
- Terminal: 15 px Maple Mono NF, extra line spacing, stable nonblinking cursor, pointer hidden while typing. Built-in dark appearance, reduced effects, about 110% UI zoom.
- Compact status bar shows Claude, Codex and resource usage; limits are expressed as percentage remaining.
- Confirmation prompts protect pinned tabs, active agent/terminal sessions, and workspace deletion.

## Workflow

Use the native workspace sidebar for project navigation, the native Agents view for attention and conversation browsing, and the right sidebar for contextual tools. Agent Pod is optional monitoring, not a replacement for built-in navigation. Open it exclusively as a center tab via **+ → Agent Pod**. Use `Ctrl+Tab` for most-recent tabs, `Cmd+,` for Settings, and the Settings **Shortcuts** screen to inspect or adjust your actual bindings. The preset does not overwrite custom keyboard bindings or individual workspace layout/history.

## Apply

Quit Orca completely, run `zsh ~/.workbench/bootstrap.sh orca-preferences` from Terminal, then reopen Orca. A private backup is made before importing updated preferences. `zsh ~/.workbench/bootstrap.sh orca-preferences --check` checks drift only. The preset intentionally excludes accounts, credentials, project paths, conversations, and plugin approval records. Agent availability and default agent/chat choices are captured from the user's selected configuration.
