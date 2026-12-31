// The one place that says where the mods' pure code lives. Nothing is copied: the bundler takes
// these files as they are when the extension is built.

export * as map from '../../../mods/agent-map/hooks/core.ts'
export * as band from '../../../mods/status-band/hooks/core.ts'
export { PALETTE, washOf } from '../../../mods/session-tint/hooks/core.ts'
export { drawMap, TASK_GROUPS } from '../../../mods/agent-map/hooks/draw.ts'

export type { Area, AreaStat, FileTouch, MapAgent, MapTask, PlanTask } from '../../../mods/agent-map/types/index.d.ts'
export type { Agent, Limit, Task, Turn, Usage } from '../../../mods/status-band/types/index.d.ts'
