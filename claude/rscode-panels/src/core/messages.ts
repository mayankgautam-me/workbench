// What the map's page may say to the host, checked field by field. Anything else is dropped: a
// page names a component, never a path to open.

import type { Area, AreaStat, MapAgent, MapTask } from './mods.ts'

export type FromMap = { type: 'ready'; root: string } | { type: 'openPlan'; id: string }
export type ToMap =
  | { type: 'map'; root: string; areas: Area[]; stats: Record<string, AreaStat>; agents: MapAgent[]; tasks: MapTask[] }
  | { type: 'none'; text: string }

const isText = (v: unknown, max: number): v is string => typeof v === 'string' && v.length <= max

export const parseMapMessage = (m: unknown): FromMap | null => {
  if (m === null || typeof m !== 'object') return null
  const o = m as Record<string, unknown>
  if (o.type === 'ready') return { type: 'ready', root: isText(o.root, 4096) ? o.root : '' }
  if (o.type === 'openPlan' && isText(o.id, 200)) return { type: 'openPlan', id: o.id }
  return null
}
