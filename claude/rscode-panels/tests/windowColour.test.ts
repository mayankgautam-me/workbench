import { afterAll, expect, test } from 'bun:test'
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

import { PALETTE } from '../src/core/mods.ts'
import { ORDER, SETTINGS, colourOf, keepOutOfGit, nextColour, readColours, withTint } from '../src/core/windowColour.ts'

const home = realpathSync(mkdtempSync(join(tmpdir(), 'claude-panels-colour-')))
afterAll(() => rmSync(home, { recursive: true, force: true }))
const git = (cwd: string, ...args: string[]) => execFileSync('git', ['-c', 'core.hooksPath=/dev/null', ...args], { cwd, encoding: 'utf8' })
const repo = (name: string) => { const dir = join(home, name); mkdirSync(dir); git(dir, 'init', '-q'); return dir }
const settings = (dir: string) => { mkdirSync(join(dir, '.vscode'), { recursive: true }); writeFileSync(join(dir, SETTINGS), '{}\n') }
const exclude = (dir: string) => readFileSync(join(dir, '.git/info/exclude'), 'utf8')
const themes = { dark: 'D', light: 'L' }

test('a project keeps its colour, and the first nine all differ', () => {
  const file = join(home, 'data', 'colours.json')
  const given = ORDER.map((_, i) => colourOf(file, `/p${i}`))
  expect(new Set(given).size).toBe(ORDER.length)
  expect(ORDER.every(name => name in PALETTE)).toBe(true)
  expect(colourOf(file, '/p3')).toBe(given[3]!)
  expect(colourOf(file, '/p9')).toBe(ORDER[0]!)
  writeFileSync(file, '{"colours":{"/a":"blue","/b":"no such colour"}}')
  expect(readColours(file)).toEqual({ '/a': 'blue' })
  expect(nextColour(readColours(file))).toBe('orange')
})

test('both bars are tinted for dark and light, and other overrides stay', () => {
  const out = withTint({ 'editor.background': '#111111', '[D]': { 'tab.border': '#222222' } }, 'blue', themes) as Record<string, Record<string, string>>
  expect(out['editor.background'] as unknown).toBe('#111111')
  expect(out['[D]']!['tab.border']).toBe('#222222')
  for (const key of ['[D]', '[L]']) expect(out[key]!['titleBar.activeBackground']).toBe(out[key]!['statusBar.background']!)
  expect(out['[D]']!['statusBar.background']).not.toBe(out['[L]']!['statusBar.background'])
  expect(out['[D]']!['titleBar.activeForeground']).not.toBe(out['[L]']!['titleBar.activeForeground'])
  expect(withTint(out, 'blue', themes)).toBeNull()
  expect(withTint(out, 'green', themes)).not.toBeNull()
})

test('a title bar colour someone chose for the folder is left alone', () => {
  expect(withTint({ 'titleBar.activeBackground': '#ff0000' }, 'blue', themes)).toBeNull()
  expect(withTint({ '[D]': { 'titleBar.activeBackground': '#ff0000' } }, 'blue', themes)).toBeNull()
})

test('the settings file stays out of git, and one git tracks is not written', async () => {
  const plain = join(home, 'plain'); mkdirSync(plain)
  expect(await keepOutOfGit(plain)).toBe(true)

  const fresh = repo('fresh')
  mkdirSync(join(fresh, 'sub'))
  expect(await keepOutOfGit(fresh)).toBe(true)
  expect(await keepOutOfGit(join(fresh, 'sub'))).toBe(true)
  settings(fresh); settings(join(fresh, 'sub'))
  expect(git(fresh, 'status', '--porcelain')).toBe('')
  const before = exclude(fresh)
  await keepOutOfGit(fresh)
  expect(exclude(fresh)).toBe(before)

  const tracked = repo('tracked')
  settings(tracked); git(tracked, 'add', '.')
  expect(await keepOutOfGit(tracked)).toBe(false)

  const theirs = repo('theirs')
  settings(theirs)
  expect(await keepOutOfGit(theirs)).toBe(true)
  expect(git(theirs, 'status', '--porcelain')).toContain('.vscode')
})
