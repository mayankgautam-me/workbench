import { afterAll, expect, test } from 'bun:test'
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

import { ago, branchOf, buildProjects, cloneRoot, match, parseProjectsMessage, readRecent, scanClones, tilde, withOpened, writeRecent } from '../src/core/projects.ts'

const home = realpathSync(mkdtempSync(join(tmpdir(), 'claude-panels-projects-')))
afterAll(() => rmSync(home, { recursive: true, force: true }))
const repo = (path: string, head = 'ref: refs/heads/main') => { mkdirSync(join(path, '.git'), { recursive: true }); writeFileSync(join(path, '.git', 'HEAD'), head + '\n'); return path }
const root = join(home, 'Projects')
const a = repo(join(root, 'Personal', 'alpha'))
const b = repo(join(root, 'Fabrolabs', 'beta'), 'ref: refs/heads/feature/x')
const c = repo(join(root, 'Fabrolabs', 'gamma'), '0123456789abcdef')
mkdirSync(join(root, 'Personal', 'not-a-repo'), { recursive: true })
const loose = repo(join(home, 'loose'))

test('the clone folder is the saved one, else ~/Projects', () => {
  expect(cloneRoot(home)).toBe(root)
  mkdirSync(join(home, '.local/state/workbench'), { recursive: true })
  writeFileSync(join(home, '.local/state/workbench/github-clones.json'), JSON.stringify({ root: '/elsewhere' }))
  expect(cloneRoot(home)).toBe('/elsewhere')
  rmSync(join(home, '.local'), { recursive: true })
})

test('repositories one and two levels down, branches from HEAD', () => {
  expect(scanClones(root).sort()).toEqual([b, c, a].sort())
  expect([branchOf(a), branchOf(b), branchOf(c), branchOf(join(home, 'nope'))]).toEqual(['main', 'feature/x', '0123456', ''])
})

test('recent first, newest on top, each once, then clones by group', () => {
  const file = join(home, 'data', 'projects.json')
  expect(readRecent(file)).toEqual([])
  writeRecent(file, withOpened(withOpened([], [a], 1), [loose, join(home, 'gone')], 2))
  writeRecent(file, withOpened(readRecent(file), [a], 3))
  expect(readRecent(file).map(r => r.path)).toEqual([a, loose, join(home, 'gone')])
  const out = buildProjects(readRecent(file), scanClones(root), root, home)
  expect(out.recent.map(p => [p.name, p.group, p.at])).toEqual([['alpha', 'Personal', 3], ['loose', '~', 2]])
  expect(out.groups.map(g => [g.name, g.projects.map(p => p.name)])).toEqual([['Fabrolabs', ['beta', 'gamma']]])
})

test('words the page draws', () => {
  expect(tilde(join(home, 'x'), home)).toBe('~/x')
  expect(tilde('/opt/x', home)).toBe('/opt/x')
  expect([ago(0, 30_000), ago(0, 5 * 60_000), ago(0, 3 * 3600_000), ago(0, 2 * 86400_000), ago(0, 90 * 86400_000)]).toEqual(['now', '5m', '3h', '2d', '3mo'])
  expect(match('', 'anything')).toBe(0)
  expect(match('work', 'workbench')).toBe(0)
  expect(match('wbn', 'workbench')).toBeGreaterThan(100)
  expect(match('zz', 'workbench')).toBeNull()
})

test('the page names a project; anything else is dropped', () => {
  expect(parseProjectsMessage({ type: 'open', id: '/p', newWindow: true })).toEqual({ type: 'open', id: '/p', newWindow: true })
  expect(parseProjectsMessage({ type: 'open', id: 3 })).toBeNull()
  expect(parseProjectsMessage({ type: 'forget', id: '/p' })).toEqual({ type: 'forget', id: '/p' })
  expect(parseProjectsMessage({ type: 'openFolder', extra: 1 })).toEqual({ type: 'openFolder' })
  expect(parseProjectsMessage('ready')).toBeNull()
})
