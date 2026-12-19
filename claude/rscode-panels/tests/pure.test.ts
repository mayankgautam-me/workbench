import { expect, test } from 'bun:test'

import { PAGE } from '../src/core/git-view.ts'
import { parseGraphMessage, parseMapMessage } from '../src/core/messages.ts'
import type { FromGraph } from '../src/core/messages.ts'
import { drawMap } from '../src/core/mods.ts'
import { buildMap, headingLine } from '../src/core/plan.ts'
import { parseBand } from '../src/core/sessions.ts'
import type { Band } from '../src/core/sessions.ts'
import { AMBER, RED, md, statusItems } from '../src/core/status.ts'

const NOW = 1_800_000_000_000
const session = (usage: object, more: object = {}) => parseBand(JSON.stringify({ v: 1, sessionId: 's', root: '/p', at: NOW, tint: { name: 'teal', hex: '#73daca' }, usage: { pct: 8, tokens: 16000, window: 200000, usd: 0.42, limits: [{ kind: 'five_hour', pct: 72, resetsAt: new Date(NOW + 8_040_000).toISOString() }, { kind: 'seven_day', pct: 91, resetsAt: null }], ...usage }, last: { seconds: 75, tools: 3, edits: 1 }, agents: [], tasks: [], ...more })) as Band

test('the figures, their colours and their tooltips', () => {
  const items = statusItems(session({}), null, NOW)
  expect(items.map(i => [i.id, i.text, i.color])).toEqual([['session', '$(circle-filled)', '#73daca'], ['context', 'CTX 8%', null], ['fiveHour', '5H 72%', AMBER], ['week', 'WEEK 91%', RED], ['cost', '$0.42', null]])
  expect(items[1]?.tooltip).toContain('16k of 200k tokens')
  expect(items[1]?.tooltip).toContain('last turn 1m15s, 3 tools, 1 edit')
  expect(items[2]?.tooltip).toContain('resets in 2h 14m')
})

test('agents and tasks only while they run, their words escaped', () => {
  const agent = { id: 'a', name: '[x](command:evil)', status: 'running', tool: '<img src=x>', tools: 1, startedAt: NOW - 5000, endedAt: null }
  const items = statusItems(session({}, { agents: [agent, { ...agent, id: 'b', status: 'done' }], tasks: [{ id: 't', kind: 'shell', label: 'npm run dev', status: 'running', startedAt: null, endedAt: null }] }), null, NOW)
  const running = items.find(i => i.id === 'agents')
  expect(running?.text).toBe('A 1  T 1')
  expect(running?.tooltip).not.toContain('](')
  expect(running?.tooltip).not.toContain('<img')
  expect(running?.tooltip).toContain('5s')
  expect(md('$(zap) **b** `c`')).toBe('\\$\\(zap\\) \\*\\*b\\*\\* \\`c\\`')
})

test('without a live session only the limits stay', () => {
  const kept = { at: NOW - 600_000, limits: [{ kind: 'five_hour', pct: 9, resetsAt: null }, { kind: 'seven_day', pct: 52, resetsAt: null }] }
  expect(statusItems(null, kept, NOW).map(i => i.text)).toEqual(['5H 9%', 'WEEK 52%'])
  expect(statusItems(session({}), null, NOW + 61_000)).toEqual([])
  expect(statusItems(null, null, NOW)).toEqual([])
})

test('what the pages may say', () => {
  const ask = { id: 'tag', target: { kind: 'commit', hash: 'abcdef1' }, input: 'v1', at: 'abcdef1', shown: 'git tag v1 abcdef1' }
  // Typed as the page types it, so the two sides cannot drift apart.
  const run: FromGraph = { type: 'run', ask: { ...ask, target: { kind: 'commit', hash: 'abcdef1' } } }
  expect(parseGraphMessage(run)).toEqual(run)
  const asks = [{ ...ask, target: { kind: 'commit', hash: '--all' } }, { ...ask, target: { kind: 'shell' } }, { ...ask, input: 4 }, { ...ask, at: 'HEAD' }, { ...ask, id: undefined }]
  for (const bad of [null, 'run', [], { type: 'exec' }, { type: 'run', ...ask }, ...asks.map(a => ({ type: 'run', ask: a })), { type: 'detail', hash: 'HEAD' }, { type: 'file', hash: 'abcdef1', index: -1 }, { type: 'file', hash: 'abcdef1', index: '0' }]) expect(parseGraphMessage(bad)).toBeNull()
  expect(parseGraphMessage({ type: 'view', view: { branch: 7, limit: 1e9, showTags: false } })).toEqual({ type: 'view', view: { branch: '', showRemotes: true, showTags: false, showWorktrees: true, limit: 20000 } })
  expect(parseGraphMessage({ type: 'ready' })).toMatchObject({ root: '', view: { limit: PAGE } })
  expect(parseMapMessage({ type: 'openPlan', id: 4 })).toBeNull()
})

const PLAN = '# p\n\n## Web app {#web}\ntech: svelte <x>\nfiles: [web/**]\n- [x] Done\n- [ ] Next\n\n## API {#api}\nfiles: [api/**]\nneeds: [web]\n- [~] Now\n'
test('the plan\'s areas, with their files, and the drawing made from them', () => {
  const touched = { '(unplanned)': { reads: 0, edits: 1, lastAt: 5, lastBy: 'main', recent: [{ file: 'api/x.ts', reads: 0, edits: 1, at: 5 }] } }
  const map = buildMap(PLAN, ['web/a.ts', 'web/b.ts', 'readme', '.claude/x'], touched, [])
  expect(map.areas.map(a => [a.path, a.files])).toEqual([['web', 2], ['api', 0], ['(unplanned)', 1]])
  expect(map.stats.api?.edits).toBe(1)
  expect(buildMap('# nothing', null, {}, []).areas).toEqual([])
  expect(headingLine(PLAN, 'api')).toBe(8)
  expect(headingLine(PLAN, 'gone')).toBe(0)
  const drawn = drawMap({ ...map, width: 900 })
  expect(drawn.source.startsWith('<svg')).toBe(true)
  expect(drawn.source).not.toContain('<x>')
  // No inline style: the pages' policy would drop it.
  expect(drawn.source).not.toContain('style=')
  expect(drawn.cards.map(c => c.path).sort()).toEqual(['(unplanned)', 'api', 'web'])
})
