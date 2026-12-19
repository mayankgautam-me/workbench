// What the pages may say to the host, checked field by field. Anything else is dropped: a page
// names things (a commit, an action's id, a row's number) and never a command or a path to open.

import type { Area, AreaStat, Detail, MapAgent, MapTask, Repo, Target } from './mods.ts'
import { PAGE } from './git-view.ts'
import type { View } from './git-view.ts'
import type { ActionAsk, Said } from './git.ts'

export type FromGraph =
  | { type: 'ready'; root: string; view: View }
  | { type: 'view'; view: View }
  | { type: 'detail'; hash: string; against: string | null }
  | { type: 'file'; hash: string; against: string | null; index: number }
  | { type: 'change'; index: number; path: string }
  | { type: 'run'; ask: ActionAsk }
  | { type: 'refresh' }
export type ToGraph =
  | { type: 'repo'; repo: Repo; view: View }
  | { type: 'detail'; detail: Detail }
  | { type: 'said'; said: Said }
  | { type: 'busy'; isBusy: boolean }
  | { type: 'none'; text: string }
export type FromMap = { type: 'ready'; root: string } | { type: 'openPlan'; id: string }
export type ToMap =
  | { type: 'map'; root: string; areas: Area[]; stats: Record<string, AreaStat>; agents: MapAgent[]; tasks: MapTask[] }
  | { type: 'none'; text: string }

type Obj = Record<string, unknown>
const obj = (v: unknown): Obj | null => (v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Obj) : null)
const isText = (v: unknown, max = 1000): v is string => typeof v === 'string' && v.length <= max
const isHash = (v: unknown): v is string => typeof v === 'string' && /^[0-9a-f]{7,64}$/.test(v)
const isIndex = (v: unknown): v is number => Number.isInteger(v) && (v as number) >= 0
const VIEW_MAX = 20000

export const readView = (v: unknown): View => {
  const o = obj(v) ?? {}
  return {
    branch: isText(o.branch, 300) ? o.branch : '',
    showRemotes: o.showRemotes !== false, showTags: o.showTags !== false, showWorktrees: o.showWorktrees !== false,
    limit: isIndex(o.limit) ? Math.min(VIEW_MAX, Math.max(PAGE, o.limit)) : PAGE,
  }
}
const readTarget = (v: unknown): Target | null => {
  const o = obj(v)
  if (!o) return null
  switch (o.kind) {
    case 'commit': return isHash(o.hash) ? { kind: 'commit', hash: o.hash } : null
    case 'head': case 'remote': case 'tag': case 'stash': return isText(o.name, 300) && o.name ? { kind: o.kind, name: o.name } : null
    case 'changes': case 'repo': case 'operation': return { kind: o.kind }
    default: return null
  }
}

export const parseGraphMessage = (m: unknown): FromGraph | null => {
  const o = obj(m)
  if (!o) return null
  const against = isHash(o.against) ? o.against : null
  switch (o.type) {
    case 'ready': return { type: 'ready', root: isText(o.root, 4096) ? o.root : '', view: readView(o.view) }
    case 'view': return { type: 'view', view: readView(o.view) }
    case 'refresh': return { type: 'refresh' }
    case 'detail': return isHash(o.hash) ? { type: 'detail', hash: o.hash, against } : null
    case 'file': return isHash(o.hash) && isIndex(o.index) ? { type: 'file', hash: o.hash, against, index: o.index } : null
    case 'change': return isIndex(o.index) && isText(o.path, 4096) ? { type: 'change', index: o.index, path: o.path } : null
    case 'run': {
      const a = obj(o.ask)
      const target = readTarget(a?.target)
      if (!a || !target || !isText(a.id, 40) || !isText(a.input, 300) || !isText(a.shown, 2000) || !(a.at === null || isHash(a.at))) return null
      return { type: 'run', ask: { id: a.id, target, input: a.input, at: a.at, shown: a.shown } }
    }
    default: return null
  }
}
export const parseMapMessage = (m: unknown): FromMap | null => {
  const o = obj(m)
  if (o?.type === 'ready') return { type: 'ready', root: isText(o.root, 4096) ? o.root : '' }
  if (o?.type === 'openPlan' && isText(o.id, 200)) return { type: 'openPlan', id: o.id }
  return null
}
