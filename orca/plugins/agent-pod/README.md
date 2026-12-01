# Agent Pod

A professional agent command center for Orca: **Overview**, **Compact**, and **Project Map**. No external assets, network calls, or build step.

- **Overview:** an animated isometric operations floor with a responsive multi-bay layout, compact workspace plan boards and a bay for each workspace. Provider-coloured robot workstations visibly type, request input or rest as their live status changes. Agents occupy illustrated workstations with live monitor status, linked reported subagent consoles, task tiles and background-job racks. Select a station to open its inspector for full activity and navigation. Workspace plan progress and Project Map remain accessible from each bay. Counts are observations, not an authoritative provider roster.
- **Task sources:** Orca-assigned tasks; explicitly reported `TodoWrite`, `update_plan`, `TaskCreate`, `TaskUpdate`, `TaskList`; and background commands with reported task/session IDs. Workspace `PLAN.md` tasks are clearly separate from agent-assigned tasks.
- **Subagents:** distinguish a delegation request from a confirmed reported child ID, and update lifecycle only when explicit status reports arrive. No child identity is guessed. Native chats or remote agents may not expose these tool events; a dash means no report, not zero actual work.
- **Compact:** a grouped, keyboard-accessible list for crowded workspaces. **Project Map:** the original Claude map of a workspace’s `PLAN.md`.
- **Navigate:** click **Open agent** to focus a terminal agent; native chats open their workspace because the public API cannot focus a particular native chat. Use the Project Map link on a workspace to drill into its plan.
- **Search and filter:** combine agent/task search, workspace picker and status counters. Attention-needed agents are prioritized. **Clear filters** restores the full list.
- **Expanded view:** expand any tab to use the entire panel, with browser fullscreen when Orca permits it. Exit with Esc. Demo mode shows simulated examples; it never navigates real workspaces.

Panel keyboard shortcuts: `/` focuses search; `1`, `2`, and `3` switch Overview, Compact, and Project Map; `Esc` closes expanded mode. The selected view is remembered across reloads (the old stored `ocean` key now opens Overview).

## Project Map (v0.3.0)

The third tab provides an at-a-glance progress summary, task visibility controls and a responsive graph. It is a port of the Workbench [Claude Project Map](../../../claude/mods/agent-map/README.md). It reuses the actual pure parser, lint, dependency ranking, glob matching, and SVG drawing logic from that mod (vendored in `src/project-map/core.ts`, `draw.ts`, and `types.ts`, under the Workbench GPL-3.0 license). The Claude mod is unchanged; the adapter replaces its engine-specific calls with Orca’s workspace and agent APIs.

Choose a local workspace — including one with no active agents — to display its root `PLAN.md`. The map refreshes while visible, including when an external shell edits the plan. Cards show task counts, progress, blocked and active tasks, technology, dependency arrows, recently read/edited files, unplanned files, and live agent positions/movement wherever Orca exposes the tool information. On narrow panels, cards stack in dependency order, as in the original. Dependency and agent-trail routes reserve independent ports and lanes: 22 logical SVG pixels of clearance from unrelated cards and 16 between parallel line centers. Intentional entry/exit ports meet their own cards; unavoidable perpendicular crossings have a visible gap. Dense graphs expand horizontally rather than squeezing tracks. Use the fold buttons or component picker to expand task groups, **Check plan** to see lint errors/notes and **PLAN.md format** for the same template. Demo mode supplies an example without reading real files.

The existing Claude mod has richer engine-level subagent, prompt composition, background-task notifications and reconciliation APIs than Orca’s public plugin host. This integration uses only the agents and tools Orca exposes. A native chat without tool events shows at the session card as working/thinking; its component is not guessed. Background task rows reflect explicitly reported starts, stops and output status, not an authoritative task list. Remote workspaces are identified but not read from the local machine. The plan check is visual; it does not inject warnings into agents, auto-submit prompts, or create/rewrite project plans. Continue using the same plan-first convention for all agents.

## Open as a center tab

In Orca’s tab-bar **+** menu, choose **Agent Pod**. This uses Orca’s supported custom-editor/new-file contribution: an untitled `.agentpod` document opens the same dashboard in the center alongside terminal/browser tabs. The dashboard is read-only — it never edits the marker document or writes a file unless you deliberately save that document yourself. Orca does not currently expose a separate, non-file virtual plugin-tab contribution. Agent Pod is center-tab-only; it adds no right-sidebar panel. Orca displays the backing filename in its tab label; a marker named exactly `Agent Pod` (without an extension) is also supported for a clean tab title. The + menu creates an untitled filename by design.

The center view uses the same live worker, filters, settings and project maps with an adaptive wide layout.

## Install locally

From this folder, run:

```sh
orca plugin validate . --json
orca plugin dev load . --json
```

Review Orca’s approval prompt and repeat with the fingerprint it prints. Open **Agent Pod** from the tab-bar **+** menu. To open an existing `.agentpod` marker, use `orca plugin open local.agent-pod --editor <file>.agentpod --json`. Disable or unload it with `orca plugin dev unload . --json`.

Requires Orca 1.4.259 or later. The trusted worker runs locally with your OS account privileges. The manifest requests `workspace:read`, `agent:read`, `settings:own`, and `workspace:write` (used only for explicit workspace opening and terminal focus), plus the `agent.tool.before` and `agent.tool.after` hooks. Both are used only to observe, never deny, rewrite or delay a tool call. It does not launch agents, send terminal input, or modify workspace files. The Project Map worker reads the selected local workspace’s regular root `PLAN.md` and runs only read-only `git ls-files` for file counts. Tool names and short details are kept in memory, not written to disk; turn off **Show file names and commands** in plugin settings for less visible detail. Only agents and tool events exposed by Orca’s plugin APIs appear; unavailable sessions are not inferred from history.

## Development

```sh
orca plugin test . --json
orca plugin check . --json
npx tsc -p .
orca plugin dev watch . --check --json
```

The worker and panel use a shared protocol (`src/protocol.ts`). Orca transpiles TypeScript at load time. `src/panel/` contains the overview, compact navigator, live bridge, Project Map panel and demo data. `src/overview/` contains the bounded observation tracker and tests. Tests cover snapshots, tool event batching, safe navigation, search/status filtering, plan parsing and rendering, plan file access, live tool attribution and background-task reports. HTML panels require a live rendering check in Orca; `plugin check` does not render them.

### Shared execution activity

Overview includes an expandable, host-wide **Execution activity** summary when Workbench lifecycle adapters are configured. It reads bounded, aggregate provider counters from the local state file; no prompts, commands, session identifiers, token estimates or costs are recorded. Demo mode does not display real counters. Orca agent status, plan progress, task dependencies and the station inspector remain the source of workspace-specific activity.
