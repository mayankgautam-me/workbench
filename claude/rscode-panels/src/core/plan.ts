// The project map's areas: PLAN.md's components with the files each claims, as the agent-map mod
// reads them.

import { map as M } from './mods.ts'
import type { Area, AreaStat, MapAgent } from './mods.ts'

export type MapView = { areas: Area[]; stats: Record<string, AreaStat>; agents: MapAgent[] }

/** `files` is the project as git lists it, null where git cannot say; the rest is the live session's, empty without one. */
export const buildMap = (planText: string, files: readonly string[] | null, stats: Record<string, AreaStat>, agents: readonly MapAgent[]): MapView => {
  const plan = M.parsePlan(planText)
  if (plan.length === 0) return { areas: [], stats: {}, agents: [] }
  // Claude's own folder (worktrees, launch settings) is not part of the project.
  const mine = (files ?? []).filter(f => f && !f.startsWith('.claude/'))
  const counts = new Map<string, number>()
  let unclaimed = 0
  for (const f of mine) {
    let isClaimed = false
    for (const c of plan) {
      if (!(c.globs ?? []).some(g => M.matchesGlob(g, f))) continue
      counts.set(c.path, (counts.get(c.path) ?? 0) + 1)
      isClaimed = true
    }
    if (!isClaimed) unclaimed += 1
  }
  const areas: Area[] = plan.map(c => ({ ...c, files: counts.get(c.path) ?? 0 }))
  const rehomed = M.rehomeUnplanned(stats, plan)
  const isTouched = rehomed[M.UNPLANNED_AREA] !== undefined
  if (unclaimed > 0 || isTouched) areas.push({ path: M.UNPLANNED_AREA, title: 'Unplanned files', files: unclaimed })
  return { areas, stats: rehomed, agents: agents.map(a => M.rehomeAgent(a, plan, !isTouched && unclaimed === 0)) }
}

/** The line (from 0) a component's heading is on; 0 for a card that is no component. */
export const headingLine = (planText: string, id: string) =>
  Math.max(0, planText.split('\n').findIndex(l => /^##\s+.+?\s*\{#([\w-]+)\}\s*$/.exec(l)?.[1] === id))
