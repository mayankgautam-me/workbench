// What the mods write about their sessions: reading it, choosing the session to show, and the
// small files that pass between the two sides. No vscode here, so all of it is tested directly.

import { chmodSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, statSync, watch, writeFileSync } from 'node:fs'
import type { FSWatcher } from 'node:fs'
import { homedir } from 'node:os'
import { join } from 'node:path'

import type { Agent, AreaStat, FileTouch, Limit, MapAgent, MapTask, Task, Turn, Usage } from './mods.ts'

export const DATA_DIR = join(homedir(), '.cache', 'workbench', 'rscode')
/** A session refreshes its files about every 15 s: one this old has ended. */
export const LIVE_MS = 60_000
export const KEEP_MS = 24 * 3600_000
export const OPEN_MS = 10_000

export type Tint = { name: string; hex: string }
export type Band = { kind: 'band'; sessionId: string; root: string; at: number; tint: Tint | null; usage: Usage; last: Turn | null; agents: Agent[]; tasks: Task[] }
export type MapData = { kind: 'map'; sessionId: string; root: string; at: number; stats: Record<string, AreaStat>; agents: MapAgent[]; tasks: MapTask[] }
export type OpenRequest = { view: 'graph' | 'map'; root: string; at: number }

// ── Reading what another process wrote ───────────────────────────────────────────────────────
// Every field is checked and anything unexpected dropped: the files are data, not trusted input.

type Obj = Record<string, unknown>
const obj = (v: unknown): Obj | null => (v !== null && typeof v === 'object' && !Array.isArray(v) ? (v as Obj) : null)
const str = (v: unknown, max = 400): string => (typeof v === 'string' ? v.slice(0, max) : '')
const strOrNull = (v: unknown, max = 400): string | null => (typeof v === 'string' ? v.slice(0, max) : null)
const num = (v: unknown): number => (typeof v === 'number' && Number.isFinite(v) ? v : 0)
const numOrNull = (v: unknown): number | null => (typeof v === 'number' && Number.isFinite(v) ? v : null)
const list = <T>(v: unknown, read: (o: Obj) => T | null, max = 64): T[] =>
  Array.isArray(v) ? v.slice(0, max).flatMap(x => { const o = obj(x); const r = o && read(o); return r ? [r] : [] }) : []
const oneOf = <T extends string>(v: unknown, of: readonly T[], otherwise: T): T => (of.includes(v as T) ? (v as T) : otherwise)

const readLimit = (o: Obj): Limit | null =>
  typeof o.kind === 'string' && numOrNull(o.pct) !== null ? { kind: str(o.kind, 60), pct: num(o.pct), resetsAt: strOrNull(o.resetsAt, 60) } : null
const readUsage = (v: unknown): Usage => {
  const o = obj(v) ?? {}
  return { pct: numOrNull(o.pct), tokens: numOrNull(o.tokens), window: numOrNull(o.window), usd: numOrNull(o.usd), limits: list(o.limits, readLimit), ...(o.isEstimated === true ? { isEstimated: true } : {}) }
}
const readTouch = (o: Obj): FileTouch | null => (str(o.file) ? { file: str(o.file), reads: num(o.reads), edits: num(o.edits), at: num(o.at) } : null)
const readStat = (o: Obj): AreaStat => ({
  reads: num(o.reads), edits: num(o.edits), lastAt: num(o.lastAt), lastBy: str(o.lastBy),
  ...(typeof o.lastFile === 'string' ? { lastFile: str(o.lastFile) } : {}),
  ...(numOrNull(o.lastFileCalls) !== null ? { lastFileCalls: num(o.lastFileCalls) } : {}),
  ...(Array.isArray(o.recent) ? { recent: list(o.recent, readTouch) } : {}),
})

const head = (text: string) => {
  let parsed: unknown
  try { parsed = JSON.parse(text) } catch { return null }
  const o = obj(parsed)
  return o && o.v === 1 && numOrNull(o.at) !== null ? o : null
}
export const parseBand = (text: string): Band | null => {
  const o = head(text)
  if (!o || !str(o.sessionId) || !str(o.root, 4096)) return null
  const tint = obj(o.tint)
  const last = obj(o.last)
  return {
    kind: 'band', sessionId: str(o.sessionId), root: str(o.root, 4096), at: num(o.at),
    tint: tint && /^#[0-9a-f]{6}$/i.test(str(tint.hex)) ? { name: str(tint.name, 60), hex: str(tint.hex) } : null,
    usage: readUsage(o.usage),
    last: last ? { seconds: num(last.seconds), tools: num(last.tools), edits: num(last.edits) } : null,
    agents: list(o.agents, (a): Agent | null => (str(a.id) ? { id: str(a.id), name: str(a.name) || 'agent', status: oneOf(a.status, ['running', 'done', 'failed'], 'done'), tool: strOrNull(a.tool), tools: num(a.tools), startedAt: numOrNull(a.startedAt), endedAt: numOrNull(a.endedAt) } : null)),
    tasks: list(o.tasks, (t): Task | null => (str(t.id) ? { id: str(t.id), kind: str(t.kind, 60), label: str(t.label), status: oneOf(t.status, ['running', 'done', 'failed'], 'done'), startedAt: numOrNull(t.startedAt), endedAt: numOrNull(t.endedAt) } : null)),
  }
}
export const parseMap = (text: string): MapData | null => {
  const o = head(text)
  if (!o || !str(o.sessionId) || !str(o.root, 4096)) return null
  const stats: Record<string, AreaStat> = {}
  for (const [key, value] of Object.entries(obj(o.stats) ?? {}).slice(0, 500)) {
    const stat = obj(value)
    if (stat && key !== '__proto__') stats[key.slice(0, 200)] = readStat(stat)
  }
  return {
    kind: 'map', sessionId: str(o.sessionId), root: str(o.root, 4096), at: num(o.at), stats,
    agents: list(o.agents, (a): MapAgent | null => (str(a.id) ? {
      id: str(a.id), name: str(a.name) || 'agent', status: oneOf(a.status, ['running', 'idle', 'done', 'failed'], 'idle'), area: strOrNull(a.area), doing: strOrNull(a.doing),
      ...(Array.isArray(a.trail) ? { trail: a.trail.filter((t): t is string => typeof t === 'string').slice(-8) } : {}),
      file: strOrNull(a.file), loose: a.loose === true, ...(numOrNull(a.movedAt) !== null ? { movedAt: num(a.movedAt) } : {}),
      lastTool: strOrNull(a.lastTool), tools: num(a.tools), startedAt: numOrNull(a.startedAt), endedAt: numOrNull(a.endedAt),
    } : null)),
    tasks: list(o.tasks, (t): MapTask | null => (str(t.id) ? { id: str(t.id), kind: str(t.kind, 60), what: str(t.what), area: strOrNull(t.area), status: oneOf(t.status, ['running', 'done', 'failed', 'stopped'], 'done'), startedAt: numOrNull(t.startedAt), endedAt: numOrNull(t.endedAt) } : null)),
  }
}
export const parseOpen = (text: string): OpenRequest | null => {
  const o = head(text)
  return o && (o.view === 'graph' || o.view === 'map') && str(o.root, 4096) ? { view: o.view, root: str(o.root, 4096), at: num(o.at) } : null
}

// ── Choosing ─────────────────────────────────────────────────────────────────────────────────

const trim = (path: string) => path.replace(/\/+$/, '') || '/'
export const isSame = (a: string, b: string) => trim(a) === trim(b)
export const isInside = (path: string, folder: string) => isSame(path, folder) || trim(path).startsWith(trim(folder) === '/' ? '/' : `${trim(folder)}/`)

/**
 * The session to show for these folders: the live one that started last. A session of the folder
 * itself goes before one in a folder inside it. "Started last" is when this window first saw it,
 * not its newest file: two sessions each refreshing every few seconds would otherwise take turns.
 */
export const pickSession = <S extends { sessionId: string; root: string; at: number }>(
  sessions: readonly S[], folders: readonly string[], now: number, firstSeen: (id: string) => number = () => 0,
): S | null => {
  const live = sessions.filter(s => now - s.at <= LIVE_MS)
  const newest = (from: readonly S[]) => [...from].sort((a, b) => firstSeen(b.sessionId) - firstSeen(a.sessionId) || b.at - a.at)[0] ?? null
  return newest(live.filter(s => folders.some(f => isSame(s.root, f)))) ?? newest(live.filter(s => folders.some(f => isInside(s.root, f))))
}

/** The plan limits are the account's: the last reading from any session, for while none is live. */
export const lastLimits = (bands: readonly Band[], now: number): { limits: Limit[]; at: number } | null => {
  const last = bands.filter(b => b.usage.limits.length > 0 && now - b.at <= KEEP_MS).sort((a, b) => b.at - a.at)[0]
  if (!last) return null
  // A window whose reset has passed starts again at zero, as the band has it.
  return { at: last.at, limits: last.usage.limits.map(l => (l.resetsAt && Date.parse(l.resetsAt) <= now ? { kind: l.kind, pct: 0, resetsAt: null } : l)) }
}

/** Whether to act on a mod's request: it is for a folder of this window, fresh, and not handled yet. */
export const isOpenWanted = (r: OpenRequest, folders: readonly string[], now: number, handledAt: number) =>
  r.at > handledAt && now - r.at < OPEN_MS && r.at - now < OPEN_MS && folders.some(f => isSame(f, r.root))

// ── The folder ───────────────────────────────────────────────────────────────────────────────

const SESSION_FILE = /^[\w.-]+\.(band|map)\.json$/
type Kept = { stamp: string; value: Band | MapData }

/** Reads the mods' folder, keeps the last good reading of each file, and says when something changed. */
export class SessionStore {
  private readonly kept = new Map<string, Kept>()
  private readonly seen = new Map<string, number>()
  private open: OpenRequest | null = null
  private watcher: FSWatcher | null = null
  private timer: ReturnType<typeof setTimeout> | null = null
  private poll: ReturnType<typeof setInterval> | null = null
  private count = 0

  constructor(readonly dir: string, private readonly onChange: () => void = () => undefined) {}

  bands = () => this.of('band') as Band[]
  maps = () => this.of('map') as MapData[]
  openRequest = () => this.open
  firstSeen = (id: string) => this.seen.get(id) ?? 0
  private of(kind: 'band' | 'map') { return [...this.kept.values()].map(k => k.value).filter(v => v.kind === kind) }

  /** Makes the folder, for this user only, and says to the mods that the extension is here. */
  announce(now = Date.now()) {
    mkdirSync(this.dir, { recursive: true, mode: 0o700 })
    chmodSync(this.dir, 0o700)
    const path = join(this.dir, 'companion.json')
    const part = `${path}.${process.pid}.tmp`
    writeFileSync(part, JSON.stringify({ v: 1, at: now }), { mode: 0o600 })
    renameSync(part, path)
  }

  /** Reads what changed since the last time; true where anything did. */
  scan(now = Date.now()): boolean {
    let names: string[]
    try { names = readdirSync(this.dir) } catch { return false }
    let isChanged = false
    const found = new Set<string>()
    const fresh: (Band | MapData)[] = []
    for (const name of names) {
      const isOpen = name === 'open.json'
      if (!isOpen && !SESSION_FILE.test(name)) continue
      const path = join(this.dir, name)
      try {
        const s = statSync(path)
        if (!s.isFile() || s.size > 4_000_000) continue
        if (!isOpen && now - s.mtimeMs > KEEP_MS) { rmSync(path, { force: true }); continue }
        found.add(name)
        if (isOpen) {
          const next = parseOpen(readFileSync(path, 'utf8'))
          if (next && JSON.stringify(next) !== JSON.stringify(this.open)) { this.open = next; isChanged = true }
          continue
        }
        const stamp = `${s.mtimeMs}:${s.size}:${s.ino}`
        if (this.kept.get(name)?.stamp === stamp) continue
        const text = readFileSync(path, 'utf8')
        const value = name.endsWith('.band.json') ? parseBand(text) : parseMap(text)
        // Half written, or not ours: the last good reading stays, and the file is read again.
        if (!value) continue
        this.kept.set(name, { stamp, value })
        fresh.push(value)
        isChanged = true
      } catch {
        // Gone or unreadable between the listing and the read: the next scan sees.
      }
    }
    for (const name of this.kept.keys()) if (!found.has(name)) { this.kept.delete(name); isChanged = true }
    for (const v of fresh.sort((a, b) => a.at - b.at)) if (!this.seen.has(v.sessionId)) this.seen.set(v.sessionId, ++this.count)
    return isChanged
  }

  start() {
    this.scan()
    const soon = () => {
      if (this.timer) return
      this.timer = setTimeout(() => { this.timer = null; if (this.scan()) this.onChange() }, 100)
    }
    const listen = () => {
      if (this.watcher) return
      try {
        this.watcher = watch(this.dir, soon)
        this.watcher.on('error', () => { this.watcher?.close(); this.watcher = null })
      } catch { this.watcher = null }
    }
    listen()
    // The slow poll backs up the watcher, and notices a session that has gone quiet.
    let beat = 0
    this.poll = setInterval(() => {
      beat += 1
      // The mods take an announcement older than 90 s for an extension that is gone.
      if (beat % 6 === 0) try { this.announce() } catch { /* the next beat tries again */ }
      listen(); this.scan(); this.onChange()
    }, 5000)
  }

  dispose() {
    this.watcher?.close()
    if (this.timer) clearTimeout(this.timer)
    if (this.poll) clearInterval(this.poll)
  }
}
