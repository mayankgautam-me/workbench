// The Projects page: a filter, the recent folders and the clones by group. All by keyboard: type to
// filter, arrows to move, Enter to open, Cmd+Enter for a new window, Cmd+Backspace to forget a recent one.

import { ago, match, tilde } from '../core/projectsView.ts'
import type { FromProjects, Project, ToProjects } from '../core/projectsView.ts'
import { api, h, onMessage, refill } from './page.ts'

/** A branch worth a word: anything but the default. */
const QUIET_BRANCHES = new Set(['main', 'master'])
let data: ToProjects | null = null
let query = ''
let selected = 0
let rows: Project[] = []
const send = (m: FromProjects) => api.postMessage(m)
const isMac = navigator.platform.toLowerCase().includes('mac')
const mod = (e: KeyboardEvent | MouseEvent) => (isMac ? e.metaKey : e.ctrlKey)

const input = h('input', { class: 'filter', 'aria-label': 'Filter projects', role: 'combobox', 'aria-controls': 'projects' })
input.placeholder = 'Open a project'
input.spellcheck = false
input.autocomplete = 'off'
const list = h('div', { class: 'projects', id: 'projects', role: 'listbox' })
const foot = h('div', { class: 'hints dim' })
document.getElementById('app')?.append(h('main', { class: 'picker' }, h('div', { class: 'head' }, h('span', { class: 'title' }, 'Projects'), h('span', { class: 'dim count' })), input, list, foot))

const open = (p: Project, newWindow: boolean) => send({ type: 'open', id: p.id, newWindow })

const row = (p: Project, index: number, where: boolean) => {
  const el = h('div', { class: index === selected ? 'row on' : 'row', role: 'option', 'aria-selected': String(index === selected), title: p.path },
    h('span', { class: 'name' }, p.name),
    p.branch && !QUIET_BRANCHES.has(p.branch) ? h('span', { class: 'branch dim' }, p.branch) : h('span'),
    h('span', { class: 'path dim' }, where && tilde(p.path.slice(0, p.path.lastIndexOf('/')) || '/', data?.home ?? '')),
    h('span', { class: 'when dim' }, p.at ? ago(p.at, Date.now()) : ''),
  )
  el.addEventListener('mousemove', () => { if (selected !== index) { selected = index; draw() } })
  el.addEventListener('click', e => open(p, mod(e)))
  return el
}

const draw = () => {
  if (!data) return
  const recent = data.recent
  const sections: { name: string; projects: Project[] }[] = query
    ? [{ name: '', projects: [...recent, ...data.groups.flatMap(g => g.projects)]
        .map(p => ({ p, score: Math.min(match(query, p.name) ?? Infinity, (match(query, `${p.group}/${p.name}`) ?? Infinity) + 50) }))
        .filter(x => x.score < Infinity).sort((a, b) => a.score - b.score).map(x => x.p) }]
    : [{ name: 'Recent', projects: recent }, ...data.groups]
  rows = sections.flatMap(s => s.projects)
  selected = Math.max(0, Math.min(selected, rows.length - 1))
  let index = 0
  refill(list, rows.length ? sections.filter(s => s.projects.length).map(s => [
    s.name ? h('div', { class: 'section dim' }, s.name) : null,
    s.projects.map(p => row(p, index++, s.name === 'Recent' || !s.name)),
  ]) : h('div', { class: 'empty dim' }, query ? 'No project matches.' : 'No projects yet. Open a folder to start one.'))
  list.querySelector('.on')?.scrollIntoView({ block: 'nearest' })
  const total = recent.length + data.groups.reduce((n, g) => n + g.projects.length, 0)
  const count = document.querySelector('.count')
  if (count) count.textContent = String(total)
  const forget = rows[selected]?.at ? '   ⌘⌫ forget' : ''
  foot.textContent = isMac ? `↵ open   ⌘↵ new window   ⌘O folder${forget}` : `Enter open   Ctrl+Enter new window   Ctrl+O folder${forget.replace('⌘⌫', 'Ctrl+Backspace')}`
}

input.addEventListener('input', () => { query = input.value; selected = 0; draw() })
window.addEventListener('keydown', e => {
  const p = rows[selected]
  if (e.key === 'ArrowDown' || (e.ctrlKey && e.key === 'n')) { selected = Math.min(rows.length - 1, selected + 1); draw() }
  else if (e.key === 'ArrowUp' || (e.ctrlKey && e.key === 'p')) { selected = Math.max(0, selected - 1); draw() }
  else if (e.key === 'Enter' && p) open(p, mod(e))
  else if (e.key === 'Backspace' && mod(e) && p?.at) send({ type: 'forget', id: p.id })
  else if (e.key.toLowerCase() === 'o' && mod(e)) send({ type: 'openFolder' })
  else if (e.key === 'Escape' && query) { input.value = query = ''; draw() }
  else return
  e.preventDefault()
})
window.addEventListener('focus', () => input.focus())

onMessage<ToProjects>(m => {
  if (m.type !== 'projects') return
  data = m
  draw()
  input.focus()
})
send({ type: 'ready' })
input.focus()
