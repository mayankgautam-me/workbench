// The project map's page: the mod's own drawing, laid out for the tab's width, with a place to
// press over each card and a row that unfolds the task groups.

import { TASK_GROUPS, drawMap } from '../core/mods.ts'
import type { PlanTask } from '../core/mods.ts'
import type { FromMap, ToMap } from '../core/messages.ts'
import { api, button, h, onMessage, refill } from './page.ts'

type Folds = { states: PlanTask['state'][]; card: string }
type Kept = { root: string; folds: Folds; scroll: number }
type Data = Extract<ToMap, { type: 'map' }>
/** Where each card is, in the drawing's own units. */
type Card = { path: string; x: number; y: number; w: number; h: number }

const TICK_MS = 5000
const PAD = 16
const kept = (api.getState() ?? {}) as Partial<Kept>
let folds: Folds = kept.folds ?? { states: [], card: '' }
let scrollTo: number | null = kept.scroll ?? null
let data: Data | null = null
let none = ''
let source = ''
const send = (m: FromMap) => api.postMessage(m)

const toolbar = h('div', { class: 'toolbar', role: 'toolbar', 'aria-label': 'Tasks on the map' })
const scroller = h('div', { class: 'list' })
const picture = h('div', { class: 'picture' })
const drawing = h('div', { class: 'drawing', role: 'img' })
const over = h('div', { class: 'over' })
const foot = h('div', { class: 'foot' })
picture.append(drawing, over)
scroller.append(picture, foot)
document.getElementById('app')?.append(toolbar, scroller)

const keep = () => api.setState({ root: data?.root ?? kept.root ?? '', folds, scroll: scrollTo ?? scroller.scrollTop } satisfies Kept)
const setFolds = (next: Folds) => { folds = next; drawToolbar(); draw(); keep() }

const drawToolbar = () => {
  const areas = data?.areas ?? []
  // Tasks in progress are always listed, and a group no card has needs no toggle.
  const offered = TASK_GROUPS.filter(([state]) => state !== 'working' && areas.some(a => (a.taskList ?? []).some(t => t.state === state)))
  toolbar.hidden = areas.length === 0
  refill(toolbar, offered.length > 0 && h('span', { class: 'dim' }, 'Tasks'), offered.map(([state, label]) => {
    const isShown = folds.states.includes(state)
    return button(`fold:${state}`, `${isShown ? '▾' : '▸'} ${label}`, () => setFolds({ ...folds, states: isShown ? folds.states.filter(x => x !== state) : [...folds.states, state] }), { class: `toggle${isShown ? '' : ' off'}`, 'aria-pressed': String(isShown) })
  }), button('plan', 'Open PLAN.md', () => send({ type: 'openPlan', id: '' }), { class: 'act end' }))
}

const press = (path: string, e: MouseEvent) => {
  // A second press opens the component in PLAN.md, and takes back what the first one did.
  const opens = e.detail === 2 || e.metaKey || e.ctrlKey
  if (e.detail <= 2 && !e.metaKey && !e.ctrlKey) setFolds({ ...folds, card: folds.card === path ? '' : path })
  if (opens) send({ type: 'openPlan', id: path })
}

const places = new Map<string, HTMLButtonElement>()
const drawOver = (cards: readonly Card[], W: number, H: number) => {
  const titles = new Map((data?.areas ?? []).map(a => [a.path, a.title ?? a.path]))
  for (const c of cards) {
    let b = places.get(c.path)
    if (!b) {
      b = button(`card:${c.path}`, '', e => press(c.path, e), { class: 'place' })
      places.set(c.path, b)
      over.append(b)
    }
    const name = titles.get(c.path) ?? c.path
    b.setAttribute('aria-label', `${name}: ${folds.card === c.path ? 'fold' : 'unfold'} its tasks`)
    b.setAttribute('aria-expanded', String(folds.card === c.path))
    const pct = (n: number, of: number) => `${(n / of) * 100}%`
    Object.assign(b.style, { left: pct(c.x, W), top: pct(c.y, H), width: pct(c.w, W), height: pct(c.h, H) })
  }
  for (const [path, b] of places) if (!cards.some(c => c.path === path)) { b.remove(); places.delete(path) }
}

const isWorking = () => data !== null && (data.agents.some(a => a.status === 'running' || a.doing !== null) || data.tasks.some(t => t.status === 'running'))

const draw = () => {
  foot.textContent = none
  picture.hidden = data === null
  if (!data) return
  const { areas, stats, agents, tasks } = data
  const made = drawMap({ areas, stats, agents, tasks, width: scroller.clientWidth - 2 * PAD, now: Date.now(), unfolded: folds })
  // With motion turned off in the editor the map is still: the times on it go on counting.
  const next = document.body.classList.contains('vscode-reduce-motion') || matchMedia('(prefers-reduced-motion: reduce)').matches
    ? made.source.replace(/<animate\w*\b[^>]*\/>/g, '') : made.source
  if (next !== source) {
    source = next
    // The mod escapes every word it draws, and the page's policy runs no script from here.
    drawing.innerHTML = next
    drawing.setAttribute('aria-label', made.alt)
    picture.style.width = `${made.width}px`
    picture.style.height = `${made.height}px`
  }
  const box = /viewBox="0 0 ([\d.]+) ([\d.]+)"/.exec(made.source)
  drawOver((made as { cards?: Card[] }).cards ?? [], Number(box?.[1]) || made.width, Number(box?.[2]) || made.height)
  if (scrollTo !== null) { scroller.scrollTop = scrollTo; scrollTo = null }
}

let saving: ReturnType<typeof setTimeout> | undefined
scroller.addEventListener('scroll', () => { clearTimeout(saving); saving = setTimeout(keep, 250) }, { passive: true })
let lastWidth = 0
new ResizeObserver(() => {
  if (scroller.clientWidth === lastWidth) return
  lastWidth = scroller.clientWidth
  draw()
}).observe(scroller)
// While something runs the times count every beat; at rest only ages change, so every sixth will do.
let beat = 0
setInterval(() => { beat += 1; if (!document.hidden && (isWorking() || beat % 6 === 0)) draw() }, TICK_MS)

onMessage<ToMap>(m => {
  if (m.type === 'map') { data = m; none = '' } else { data = null; none = m.text }
  source = data ? source : ''
  drawToolbar()
  draw()
  keep()
})
send({ type: 'ready', root: kept.root ?? '' })
