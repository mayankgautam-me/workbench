# Agent Pod

An Orca plugin that draws every agent as an orca in a live ocean: depth is state (surface: needs you, mid-water:
working, seabed: done), pods are workspaces, bubbles are tool calls.

## Manifest {#manifest}
tech: orca-plugin.json
files: [orca-plugin.json, tsconfig.json, .gitignore, .gitattributes]
- [x] Manifest: html panel, worker, tool hook, read-only capabilities, demo setting {#manifest-setup}

## Worker {#worker}
tech: TypeScript, Orca worker API
files: [src/worker.ts, src/protocol.ts, src/tools.ts]
needs: [manifest]
- [x] Snapshot of all workspaces and their agents {#worker-snapshot}
- [x] Forward tool calls from the agent.tool.after hook, batched {#worker-tools}

## Ocean panel {#panel}
tech: HTML canvas, TypeScript
files: [src/panel/**]
needs: [worker]
- [x] Ocean scene: water, light rays, particles, seabed, kelp {#panel-scene}
- [x] Orca model and swimming by state, pods by workspace {#panel-orcas}
- [x] Tool bubbles, labels, hover details, header counts {#panel-hud}
- [x] Live data: snapshot, status events, tool posts, demo mode {#panel-data}

## Tests {#tests}
tech: orca/testing
files: [src/*.test.ts, src/panel.check.ts]
needs: [worker]
- [x] Worker tests: snapshot, tool batching, detail extraction {#tests-worker}

## Docs {#docs}
files: [README.md, PLAN.md, docs/**]
- [x] README: what it shows, access asked, how to load {#docs-readme}

## Verification
- Manifest validation, TypeScript checking, worker tests and plugin check passed.
- Live Orca panel screenshot: native Codex working and Claude done, no frame errors.

## Navigator v0.2.0
- [x] Search, workspace and status filters
- [x] Compact grouped view with attention priority
- [x] Recent activity timeline
- [x] Click-to-focus terminal or open native-chat workspace
- [x] Immersive ocean with panel keyboard shortcuts
- [x] Navigation, filter and activity tests

## Project Map integration {#project-map}
tech: Claude Project Map parser/SVG, Orca worker hooks
files: [src/project-map/**, src/panel/project-map.ts]
needs: [worker, panel]
- [x] Port parser, lint, dependency ranks and original responsive SVG renderer {#map-port}
- [x] Read selected local workspace PLAN.md without modifying files {#map-workspace}
- [x] Connect before/after tool observations, file touches, live trails and background reports {#map-live}
- [x] Replace Activity with workspace picker, task folds, plan check and demo {#map-view}
- [x] Typecheck, unit/integration tests, wide and narrow live Orca render {#map-verify}

## Interface revamp {#ui-revamp}
tech: responsive HTML/CSS, TypeScript, accessible SVG
files: [src/panel/index.html, src/panel/main.ts, src/panel/project-map.ts, src/project-map/draw.ts]
needs: [project-map]
- [x] Unified header, segmented views, status filters and responsive compact list {#ui-shell}
- [x] Project progress summary, grouped map controls and theme contrast {#ui-progress}
- [x] Remember the selected view, reset filters and expand any view {#ui-navigation}
- [x] Verify narrow and wide live rendering and demo state {#ui-verify}
- [x] Guarantee independent connector lanes and card clearance, with geometry regression tests {#ui-routing}

## Agent overview {#agent-overview}
tech: HTML/CSS, TypeScript, Orca tool observations
files: [src/overview/**, src/panel/overview.ts]
needs: [worker, project-map]
- [x] Replace Ocean with grouped expandable agent cards and workspace plan summaries {#overview-ui}
- [x] Track reported child IDs and subagent lifecycle without inventing identities {#overview-children}
- [x] Track agent task lists, background jobs and current/recent tools {#overview-tasks}
- [x] Verify live worker, demo, responsive rendering and regression tests {#overview-verify}

## Center tab {#center-tab}
tech: Orca custom editor and new-file contribution
files: [orca-plugin.json, src/panel/index.html, src/panel/main.ts]
needs: [agent-overview]
- [x] Add Agent Pod to the tab-bar + menu as a read-only untitled editor {#center-menu}
- [x] Use the shared dashboard and optimize wide center layout {#center-layout}
- [x] Verify actual custom editor rendering with an ephemeral marker file {#center-verify}
- [x] Remove the sidebar contribution and use the custom network mark for center tabs and the + menu {#center-only}

## Operations floor {#operations-floor}
files: [src/panel/operations-art.ts, src/panel/overview.ts, src/panel/index.html]
- [x] Illustrated live workspace bays with animated stations, reported delegates, task tiles and job racks {#operations-scene}
- [x] On-demand station inspector preserves detailed activity and navigation {#operations-inspector}
- [x] Responsive multi-bay layout, provider-specific robot styling and meaningful state poses {#operations-polish}

## Shared execution metrics {#execution-metrics}
files: [src/overview/execution.ts, src/overview/execution.test.ts]
- [x] Render safe host-wide lifecycle aggregates without inferring session identity or token usage {#execution-metrics-view}
