// The projects an empty window offers: the folders RSCode windows have had open, newest first,
// then every repository in the clone folder (bootstrap.sh github-clone: <root>/<owner>/<repo>).
// RSCode keeps its own recent list out of reach of extensions, so each window with a folder
// writes it here. No vscode here, so all of it is tested directly.

import { existsSync, mkdirSync, readFileSync, readdirSync, renameSync, statSync, writeFileSync } from 'node:fs'
import { homedir } from 'node:os'
import { basename, dirname, join, relative, sep } from 'node:path'

import type { FromProjects, Project, ToProjects } from './projectsView.ts'

export * from './projectsView.ts'

export type Recent = { path: string; at: number }
export const RECENT_MAX = 12
const KEEP_MAX = 50

export const recentFile = (dataDir: string) => join(dataDir, 'projects.json')

export const readRecent = (file: string): Recent[] => {
  try {
    const raw = JSON.parse(readFileSync(file, 'utf8')) as { recent?: unknown }
    if (!Array.isArray(raw.recent)) return []
    return raw.recent.filter((r): r is Recent => typeof r?.path === 'string' && typeof r?.at === 'number')
  } catch { return [] }
}

/** The list with these folders at its top, opened now. */
export const withOpened = (list: Recent[], paths: string[], now: number): Recent[] => {
  const fresh = paths.map(path => ({ path, at: now }))
  return [...fresh, ...list.filter(r => !paths.includes(r.path))].slice(0, KEEP_MAX)
}

export const writeRecent = (file: string, list: Recent[]) => {
  mkdirSync(dirname(file), { recursive: true })
  const temp = `${file}.${process.pid}.tmp`
  writeFileSync(temp, JSON.stringify({ v: 1, recent: list }) + '\n')
  renameSync(temp, file)
}

/** Where bootstrap.sh cloned the repositories, else ~/Projects. */
export const cloneRoot = (home = homedir()) => {
  try {
    const saved = JSON.parse(readFileSync(join(home, '.local/state/workbench/github-clones.json'), 'utf8')) as { root?: unknown }
    if (typeof saved.root === 'string' && saved.root) return saved.root
  } catch { /* not set up: the default */ }
  return join(home, 'Projects')
}

const isRepo = (dir: string) => existsSync(join(dir, '.git'))
const dirs = (dir: string) => {
  try { return readdirSync(dir, { withFileTypes: true }).filter(d => d.isDirectory() && !d.name.startsWith('.')).map(d => join(dir, d.name)) } catch { return [] }
}

/** Repositories at <root>/<repo> and <root>/<group>/<repo>. */
export const scanClones = (root: string): string[] => {
  const found: string[] = []
  for (const top of dirs(root)) {
    if (isRepo(top)) found.push(top)
    else found.push(...dirs(top).filter(isRepo))
  }
  return found
}

/** The checked-out branch, from .git/HEAD; a worktree's .git file points at its own HEAD. */
export const branchOf = (dir: string): string => {
  try {
    let git = join(dir, '.git')
    if (statSync(git).isFile()) git = readFileSync(git, 'utf8').replace(/^gitdir:\s*/, '').trim()
    const head = readFileSync(join(git, 'HEAD'), 'utf8').trim()
    return head.startsWith('ref: refs/heads/') ? head.slice(16) : head.slice(0, 7)
  } catch { return '' }
}

const groupOf = (path: string, root: string, home: string) => {
  const inRoot = relative(root, path)
  if (!inRoot.startsWith('..') && inRoot.includes(sep)) return inRoot.split(sep)[0] ?? ''
  if (!inRoot.startsWith('..')) return basename(root)
  return dirname(path) === home ? '~' : basename(dirname(path))
}

/** What the page shows: the recent folders that still exist, then the clones by group, each once. */
export const buildProjects = (recent: Recent[], clones: string[], root: string, home = homedir()): ToProjects => {
  const make = (path: string, at: number | null): Project => ({ id: path, name: basename(path), group: groupOf(path, root, home), path, branch: branchOf(path), at })
  const recentProjects = recent.filter(r => existsSync(r.path)).slice(0, RECENT_MAX).map(r => make(r.path, r.at))
  const shown = new Set(recentProjects.map(p => p.path))
  const groups = new Map<string, Project[]>()
  for (const path of clones) {
    if (shown.has(path)) continue
    const p = make(path, null)
    groups.set(p.group, [...(groups.get(p.group) ?? []), p])
  }
  return {
    type: 'projects',
    recent: recentProjects,
    groups: [...groups].sort(([a], [b]) => a.localeCompare(b)).map(([name, projects]) => ({ name, projects: projects.sort((a, b) => a.name.localeCompare(b.name)) })),
    home,
  }
}

const isText = (v: unknown, max: number): v is string => typeof v === 'string' && v.length <= max

/** What the page may say, checked field by field; it names a project the host sent, never a path to open. */
export const parseProjectsMessage = (m: unknown): FromProjects | null => {
  if (m === null || typeof m !== 'object') return null
  const o = m as Record<string, unknown>
  if (o.type === 'ready' || o.type === 'openFolder') return { type: o.type }
  if (o.type === 'open' && isText(o.id, 4096)) return { type: 'open', id: o.id, newWindow: o.newWindow === true }
  if (o.type === 'forget' && isText(o.id, 4096)) return { type: 'forget', id: o.id }
  return null
}
