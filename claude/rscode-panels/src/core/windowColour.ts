// A colour for each project's window, so several open at once are told apart: which colour, the theme
// overrides that show it, and keeping the file that holds them out of git. RSCode can only change the
// theme of one window through its folder's .vscode/settings.json. No vscode here, so all of it is tested directly.

import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { dirname, join, resolve } from 'node:path'

import { runGit } from './git.ts'
import { PALETTE, washOf } from './mods.ts'

export type Colours = Record<string, string>
/** The mods' colours in the order they are given out: the first ones are the furthest apart. */
export const ORDER = ['blue', 'orange', 'green', 'purple', 'red', 'teal', 'yellow', 'pink', 'cyan']
export const coloursFile = (dataDir: string) => join(dataDir, 'colours.json')
export const SETTINGS = '.vscode/settings.json'

const isObj = (v: unknown): v is Record<string, unknown> => v !== null && typeof v === 'object' && !Array.isArray(v)

export const readColours = (file: string): Colours => {
  try {
    const raw = JSON.parse(readFileSync(file, 'utf8')) as { colours?: unknown }
    if (!isObj(raw.colours)) return {}
    return Object.fromEntries(Object.entries(raw.colours).filter((e): e is [string, string] => ORDER.includes(e[1] as string)))
  } catch { return {} }
}

/** The colour the fewest projects have. */
export const nextColour = (colours: Colours): string => {
  const used = (name: string) => Object.values(colours).filter(c => c === name).length
  return ORDER.reduce((best, name) => (used(name) < used(best) ? name : best))
}

/** The project's colour: the same one every time, given out when it is first opened. */
export const colourOf = (file: string, root: string): string => {
  const colours = readColours(file)
  const known = colours[root]
  if (known) return known
  const name = nextColour(colours)
  mkdirSync(dirname(file), { recursive: true })
  const temp = `${file}.${process.pid}.tmp`
  writeFileSync(temp, JSON.stringify({ v: 1, colours: { ...colours, [root]: name } }, null, 2) + '\n')
  renameSync(temp, file)
  return name
}

/** The bars' backgrounds, dark and light, as in home/.rscode/User/settings.json. */
const BASE = { dark: '#010409', light: '#eff2f5' }
const AMOUNT = { dark: 0.3, light: 0.38 }
const BARS = ['titleBar.activeBackground', 'titleBar.inactiveBackground', 'statusBar.background']
/** Their text, which the themes make too faint for a coloured bar. */
const TEXT = { dark: '#d1d7e0', light: '#1f2328' }
const TEXTS = ['titleBar.activeForeground', 'titleBar.inactiveForeground', 'statusBar.foreground']
const FIRST = 'titleBar.activeBackground'

export type Themes = { dark: string; light: string }
const KINDS = ['dark', 'light'] as const
const tintOf = (name: string, kind: 'dark' | 'light') => washOf(PALETTE[name] ?? '#7aa2f7', AMOUNT[kind], BASE[kind])
const OURS = new Set(KINDS.flatMap(kind => ORDER.map(name => tintOf(name, kind))))

/** The folder's colour overrides with both bars tinted, the rest of them kept; null where nothing is to be
 *  written: it is there already, or someone chose a title bar colour for this folder themselves. */
export const withTint = (now: unknown, name: string, themes: Themes): Record<string, unknown> | null => {
  const all = isObj(now) ? now : {}
  if (typeof all[FIRST] === 'string') return null
  const out: Record<string, unknown> = { ...all }
  for (const kind of KINDS) {
    const key = `[${themes[kind]}]`
    const block = isObj(all[key]) ? all[key] : {}
    if (typeof block[FIRST] === 'string' && !OURS.has(block[FIRST])) return null
    out[key] = {
      ...block,
      ...Object.fromEntries(BARS.map(bar => [bar, tintOf(name, kind)])),
      ...Object.fromEntries(TEXTS.map(text => [text, TEXT[kind]])),
    }
  }
  return JSON.stringify(out) === JSON.stringify(all) ? null : out
}

/** Whether the folder's settings file may be written: not where git tracks it, since every tint would be a
 *  change to commit. One that is not there yet is first added to the repository's own ignore list, .git/info/exclude. */
export const keepOutOfGit = async (root: string): Promise<boolean> => {
  const where = await runGit(root, ['rev-parse', '--show-prefix', '--git-path', 'info/exclude'])
  if (where.exitCode !== 0) return true // not a repository
  const [prefix = '', exclude = ''] = where.stdout.split('\n')
  if ((await runGit(root, ['ls-files', '--', SETTINGS])).stdout.trim()) return false
  if (existsSync(join(root, SETTINGS))) return true
  if ((await runGit(root, ['check-ignore', '-q', '--', SETTINGS])).exitCode === 0) return true
  const file = resolve(root, exclude)
  const text = existsSync(file) ? readFileSync(file, 'utf8') : ''
  mkdirSync(dirname(file), { recursive: true })
  appendFileSync(file, `${text && !text.endsWith('\n') ? '\n' : ''}# The window's colour in RSCode (claude-panels)\n/${prefix}${SETTINGS}\n`)
  return true
}
