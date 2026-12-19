import { afterEach, beforeEach, expect, test } from 'bun:test'
import { existsSync, mkdtempSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

import { SessionStore, isInside, isOpenWanted, lastLimits, parseBand, parseMap, pickSession } from '../src/core/sessions.ts'

const NOW = 1_800_000_000_000
const band = (sessionId: string, root: string, at = NOW, more: object = {}) => JSON.stringify({ v: 1, sessionId, root, at, tint: { name: 'blue', hex: '#7aa2f7' }, usage: { pct: 8, tokens: 16000, window: 200000, usd: 0.42, limits: [] }, last: null, agents: [], tasks: [], ...more })

let base = '', dir = ''
beforeEach(() => { base = mkdtempSync(join(tmpdir(), 'claude-panels-')); dir = join(base, 'a', 'rscode') })
afterEach(() => rmSync(base, { recursive: true, force: true }))

test('announces itself in a folder only the user can read', () => {
  new SessionStore(dir).announce(NOW)
  expect(statSync(dir).mode & 0o777).toBe(0o700)
  expect(JSON.parse(readFileSync(join(dir, 'companion.json'), 'utf8'))).toEqual({ v: 1, at: NOW })
})

test('keeps the last good reading of a half-written file, and forgets a deleted one', () => {
  const store = new SessionStore(dir)
  store.announce()
  const path = join(dir, 's1.band.json')
  writeFileSync(path, band('s1', '/p'))
  expect(store.scan()).toBe(true)
  expect(store.scan()).toBe(false)
  writeFileSync(path, band('s1', '/p').slice(0, 60))
  expect(store.scan()).toBe(false)
  expect(store.bands()[0]?.usage.pct).toBe(8)
  writeFileSync(path, band('s1', '/p', NOW + 1, { usage: { pct: 9, limits: [] } }))
  expect(store.scan()).toBe(true)
  expect(store.bands()[0]?.usage.pct).toBe(9)
  rmSync(path)
  expect(store.scan()).toBe(true)
  expect(store.bands()).toEqual([])
})

test('deletes session files older than a day and nothing else', () => {
  const store = new SessionStore(dir)
  store.announce()
  const old = Date.now() / 1000 - 2 * 86400
  for (const name of ['x.band.json', 'x.map.json', 'notes.txt', 'open.json']) { writeFileSync(join(dir, name), '{}'); utimesSync(join(dir, name), old, old) }
  store.scan()
  expect(['x.band.json', 'x.map.json', 'notes.txt', 'open.json'].map(n => existsSync(join(dir, n)))).toEqual([false, false, true, true])
})

test('tells of a change by itself', async () => {
  let calls = 0
  const store = new SessionStore(dir, () => { calls += 1 })
  store.announce()
  store.start()
  await Bun.sleep(150)
  writeFileSync(join(dir, 's1.band.json'), band('s1', '/p'))
  for (let i = 0; i < 70 && calls === 0; i++) await Bun.sleep(100)
  store.dispose()
  expect(store.bands().map(b => b.sessionId)).toEqual(['s1'])
  expect(calls).toBeGreaterThan(0)
}, 10_000)

test('chooses the live session that started last, the folder\'s own before one inside it', () => {
  const s = (sessionId: string, root: string, at: number) => ({ sessionId, root, at })
  const order = (id: string) => ({ a: 1, b: 2, c: 3 })[id] ?? 0
  // Both are alive: which of them refreshed last does not matter.
  expect(pickSession([s('a', '/p', NOW), s('b', '/p', NOW - 9000)], ['/p'], NOW, order)?.sessionId).toBe('b')
  expect(pickSession([s('a', '/p', NOW), s('b', '/p', NOW - 61_000)], ['/p'], NOW, order)?.sessionId).toBe('a')
  expect(pickSession([s('a', '/p', NOW), s('c', '/p/sub', NOW)], ['/p'], NOW, order)?.sessionId).toBe('a')
  expect(pickSession([s('c', '/p/sub', NOW)], ['/p'], NOW, order)?.sessionId).toBe('c')
  expect(pickSession([s('c', '/other', NOW)], ['/p'], NOW, order)).toBeNull()
  expect(isInside('/project2', '/project')).toBe(false)
  expect(isInside('/project/', '/project')).toBe(true)
})

test('acts on a request once, while fresh, and only for this window', () => {
  const r = { view: 'graph' as const, root: '/p', at: NOW }
  expect(isOpenWanted(r, ['/p'], NOW + 500, 0)).toBe(true)
  expect(isOpenWanted(r, ['/p'], NOW + 500, NOW)).toBe(false)
  expect(isOpenWanted(r, ['/p'], NOW + 10_000, 0)).toBe(false)
  expect(isOpenWanted(r, ['/q'], NOW + 500, 0)).toBe(false)
})

test('drops what it does not expect', () => {
  expect(parseBand('{')).toBeNull()
  expect(parseBand('null')).toBeNull()
  expect(parseBand(JSON.stringify({ v: 2, sessionId: 's', root: '/p', at: 1 }))).toBeNull()
  const odd = parseBand(band('s', '/p', NOW, { tint: { name: 'x', hex: 'red;}' }, usage: { pct: '8', limits: [null, { kind: 'five_hour' }, { kind: 'seven_day', pct: 3 }] }, agents: [{ id: 1 }, { id: 'a', name: 5, status: 'odd' }] }))
  expect(odd?.tint).toBeNull()
  expect(odd?.usage).toEqual({ pct: null, tokens: null, window: null, usd: null, limits: [{ kind: 'seven_day', pct: 3, resetsAt: null }] })
  expect(odd?.agents).toEqual([{ id: 'a', name: 'agent', status: 'done', tool: null, tools: 0, startedAt: null, endedAt: null }])
  const map = parseMap(JSON.stringify({ v: 1, sessionId: 's', root: '/p', at: 1, stats: { web: { reads: 2, edits: '<b>', recent: [{ file: 'a.ts', reads: 1 }] }, bad: 4 }, agents: [], tasks: [] }))
  expect(map?.stats).toEqual({ web: { reads: 2, edits: 0, lastAt: 0, lastBy: '', recent: [{ file: 'a.ts', reads: 1, edits: 0, at: 0 }] } })
})

test('the last limits, a window past its reset back at zero', () => {
  const b = (at: number, resetsAt: string) => parseBand(band('s', '/elsewhere', at, { usage: { pct: 1, limits: [{ kind: 'five_hour', pct: 40, resetsAt }] } }))
  const past = b(NOW - 5000, new Date(NOW - 1000).toISOString())
  expect(past && lastLimits([past], NOW)).toEqual({ at: NOW - 5000, limits: [{ kind: 'five_hour', pct: 0, resetsAt: null }] })
  expect(past && lastLimits([past], NOW + 2 * 86_400_000)).toBeNull()
})
