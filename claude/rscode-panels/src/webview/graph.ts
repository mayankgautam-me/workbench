// The git graph's page. It draws what the host read and says what was pressed; which commands an
// action stands for is worked out here only to show them, and again by the host before it runs any.

import { graph as G } from '../core/mods.ts'
import type { Change, Commit, Detail, Ref, Repo, Target } from '../core/mods.ts'
import { PAGE } from '../core/git-view.ts'
import type { View } from '../core/git-view.ts'
import type { FromGraph, ToGraph } from '../core/messages.ts'
import type { Said } from '../core/git.ts'
import { api, button, h, onMessage, refill } from './page.ts'
import type { Child } from './page.ts'

const C = { blue: '#7aa2f7', green: '#9ece6a', amber: '#e0af68', purple: '#bb9af7', red: '#f7768e', cyan: '#7dcfff' }
const LOOK = { ok: ['✓', C.green], info: ['i', C.blue], warn: ['!', C.amber], error: ['✕', C.red] } as const
// How long a message stays; an error stays until it is dismissed or replaced.
const SAID_MS = { ok: 5000, info: 0, warn: 10000, error: 0 } as const
// The columns are fitted in cells, as the mod does it; a cell is about one character here.
const CELL_PX = 8
const FILES_SHOWN = 60
const CHANGES_SHOWN = 60
// Within this many pixels of the end, the next commits are read.
const READ_AHEAD_PX = 900

type Row = ReturnType<typeof G.layout>[number]
type Pending = { target: Target; id: string; input: string; stage: 'name' | 'confirm'; draft: string }
type Kept = { root: string; view: View; open: string | null; cursor: string | null; find: string; mark: string | null; scroll: number }

const kept = (api.getState() ?? {}) as Partial<Kept>
let view: View = kept.view ?? { branch: '', showRemotes: true, showTags: true, showWorktrees: true, limit: PAGE }
let open = kept.open ?? null
let cursor = kept.cursor ?? null
let find = kept.find ?? ''
let mark = kept.mark ?? null
let scrollTo: number | null = kept.scroll ?? null
let repo: Repo | null = null
let detail: Detail | null = null
let pending: Pending | null = null
let isBusy = false
let isLoading = false
let none = ''
let showAll = ''
let rows: Row[] = []

const send = (m: FromGraph) => api.postMessage(m)
const keep = () => {
  const state: Kept = { root: repo?.root ?? kept.root ?? '', view, open, cursor, find, mark, scroll: scrollTo ?? list.scrollTop }
  api.setState(state)
}

// ── The page ─────────────────────────────────────────────────────────────────────────────────

const toolbar = h('div', { class: 'toolbar', role: 'toolbar', 'aria-label': 'Git graph' })
const asking = h('div', { class: 'asking' })
const list = h('div', { class: 'list', role: 'listbox', 'aria-label': 'Commits', tabindex: '0' })
const rowsEl = h('div', { class: 'rows' })
const foot = h('div', { class: 'foot' })
const toast = h('div', { class: 'toast', role: 'status' })
list.append(rowsEl, foot)
document.getElementById('app')?.append(toolbar, asking, list, toast)

const search = h('input', { class: 'find', key: 'find', 'aria-label': 'Find commits' })
search.type = 'text'
search.placeholder = 'find message, author or hash'
search.spellcheck = false
search.value = find
let finding: ReturnType<typeof setTimeout> | undefined
search.addEventListener('input', () => {
  clearTimeout(finding)
  finding = setTimeout(() => { find = search.value; list.scrollTop = 0; draw(); keep() }, 120)
})

const refColor = (kind: Ref['kind'], name: string) => (kind === 'tag' ? C.amber : kind === 'remote' ? C.cyan : name === repo?.branch ? C.green : C.blue)
const refLabel = (x: Ref) => (x.kind === 'tag' ? `◇ ${x.name}` : x.name)
const two = (n: number) => String(n).padStart(2, '0')
const fmtDate = (at: number) => {
  const d = new Date(at * 1000)
  return `${d.getFullYear()}-${two(d.getMonth() + 1)}-${two(d.getDate())} ${two(d.getHours())}:${two(d.getMinutes())}`
}
const keyOf = (t: Target) => JSON.stringify(t)

const setView = (change: Partial<View>) => {
  view = { ...view, limit: PAGE, ...change }
  list.scrollTop = 0
  isLoading = true
  send({ type: 'view', view })
  drawToolbar()
  keep()
}

// ── Actions ──────────────────────────────────────────────────────────────────────────────────

const standsOn = (t: Target): string | null =>
  t.kind === 'commit' ? t.hash
    : t.kind === 'stash' ? repo?.commits.find(c => c.stash === t.name)?.hash ?? null
      : t.kind === 'head' || t.kind === 'remote' || t.kind === 'tag' ? repo?.refs.find(r => r.kind === t.kind && r.name === t.name)?.hash ?? null : null

const redraw = () => { drawToolbar(); drawAsking(); draw() }
const pick = (target: Target, action: G.Action) => {
  pending = { target, id: action.id, input: '', stage: action.asks ? 'name' : 'confirm', draft: '' }
  redraw()
  focusAsk(action.isDanger)
}
// A dangerous action starts on Cancel, so a second press of Enter cannot run it.
const focusAsk = (isDanger = false) => document.querySelector<HTMLElement>(`[data-key="${pending?.stage === 'name' ? 'ask-name' : isDanger ? 'ask-cancel' : 'ask-run'}"]`)?.focus()
const cancel = () => { pending = null; redraw(); list.focus({ preventScroll: true }) }

const actionButton = (target: Target, a: G.Action, label = a.label) => {
  const isPicked = pending !== null && pending.id === a.id && keyOf(pending.target) === keyOf(target)
  return button(`act:${keyOf(target)}:${a.id}`, label, () => pick(target, a), { class: `act${a.isDanger ? ' danger' : ''}${isPicked ? ' picked' : ''}`, disabled: isBusy })
}

/** The action picked on this target: the name it needs, then its exact commands and a yes or no. */
const ask = (target: Target): Child => {
  const p = pending
  if (!p || !repo || keyOf(p.target) !== keyOf(target)) return null
  const action = G.actionsFor(target, repo).find(a => a.id === p.id)
  if (!action) return null
  const no = button('ask-cancel', 'Cancel', cancel, { class: 'act' })
  if (p.stage === 'name') {
    const input = h('input', { key: 'ask-name', class: 'name', 'aria-label': action.asks })
    input.type = 'text'
    input.spellcheck = false
    input.value = p.draft
    input.addEventListener('input', () => { p.draft = input.value })
    const next = () => {
      const name = p.draft.trim()
      if (!G.isRefName(name)) return say({ level: 'warn', title: 'Not a name git accepts', text: `"${name}" cannot be used: letters, digits, dots, dashes and slashes, starting with a letter or digit.` })
      say(null)
      pending = { ...p, input: name, stage: 'confirm' }
      redraw()
      focusAsk(action.isDanger)
    }
    input.addEventListener('keydown', e => { if (e.key === 'Enter' && !e.isComposing) { e.preventDefault(); e.stopPropagation(); next() } })
    return h('div', { class: 'ask' }, h('span', { class: 'dim' }, `${action.asks}:`), input, button('ask-next', 'Next', next, { class: 'act' }), no)
  }
  const shown = G.commandLine(action.commands(p.input))
  const run = () => {
    pending = null
    isBusy = true
    send({ type: 'run', ask: { id: p.id, target, input: p.input, at: standsOn(target), shown } })
    redraw()
    list.focus({ preventScroll: true })
  }
  return h('div', { class: 'ask' },
    h('span', { class: 'question', color: action.isDanger ? C.red : C.amber }, `${action.isDanger ? 'This cannot be undone from here. ' : ''}Run `, h('code', {}, shown), ` on ${G.targetName(target)}?`),
    button('ask-run', 'Run', run, { class: `act strong${action.isDanger ? ' danger' : ''}`, disabled: isBusy }), no)
}

// ── The toolbar ──────────────────────────────────────────────────────────────────────────────

let toolbarSig = ''
const drawToolbar = () => {
  const r = repo
  const sig = JSON.stringify([none, view, isBusy, pending && [pending.id, pending.target], r && [r.branch, r.remotes, r.upstream, r.ahead, r.behind, r.operation, r.worktrees.length, r.refs.filter(x => x.kind !== 'tag').map(x => x.name)]])
  if (sig === toolbarSig) return
  toolbarSig = sig
  if (!r) return refill(toolbar)
  const branches = h('select', { key: 'branch', 'aria-label': 'Branch to show' })
  const option = (value: string, label: string) => { const o = h('option', {}, label); o.value = value; return o }
  branches.append(option('', 'All branches'), ...r.refs.filter(x => x.kind === 'head' || (x.kind === 'remote' && view.showRemotes)).slice(0, 200).map(x => option(x.name, x.name)))
  branches.value = view.branch
  if (branches.selectedIndex < 0) branches.value = ''
  branches.addEventListener('change', () => setView({ branch: branches.value }))
  const onOff = (key: string, label: string, isOn: boolean, color: string, press: () => void) =>
    h('button', { key, class: `toggle${isOn ? '' : ' off'}`, 'aria-pressed': String(isOn), onClick: press }, h('span', isOn ? { color } : {}, isOn ? '●' : '○'), ` ${label}`)
  const own: Target = { kind: 'repo' }
  refill(toolbar,
    branches,
    onOff('remotes', 'remotes', view.showRemotes, C.cyan, () => setView({ showRemotes: !view.showRemotes })),
    onOff('tags', 'tags', view.showTags, C.amber, () => setView({ showTags: !view.showTags })),
    r.worktrees.length > 0 && onOff('worktrees', 'worktrees', view.showWorktrees, C.purple, () => setView({ showWorktrees: !view.showWorktrees })),
    search,
    h('span', { class: 'actions' },
      // Push and Pull say how many commits each would move.
      G.actionsFor(own, r).map(a => {
        const count = a.id === 'push' ? r.ahead : a.id === 'pull' ? r.behind : 0
        return actionButton(own, a, count > 0 ? `${a.label} ${a.id === 'push' ? '↑' : '↓'}${count}` : a.label)
      }),
      button('refresh', 'Refresh', () => send({ type: 'refresh' }), { class: 'act' })),
  )
}

let askingSig = ''
const drawAsking = () => {
  const r = repo
  const own: Target = { kind: 'repo' }, op: Target = { kind: 'operation' }
  const sig = JSON.stringify([isBusy, r?.operation, r?.branch, pending && (pending.target.kind === 'repo' || pending.target.kind === 'operation') ? { ...pending, draft: '' } : null])
  if (sig === askingSig) return
  askingSig = sig
  refill(asking, r && [
    ask(own),
    r.operation && h('div', { class: 'operation' },
      h('div', { color: C.amber }, `A ${r.operation} is in progress. Resolve the conflicts in the files, then continue it; or abort it to go back to where it started.`),
      h('div', { class: 'buttons' }, G.actionsFor(op, r).map(a => actionButton(op, a))),
      ask(op)),
  ])
}

// ── An open row ──────────────────────────────────────────────────────────────────────────────

const group = (label: string, color: string | null, target: Target, actions: G.Action[]): Child =>
  actions.length === 0 ? null : [
    h('div', { class: 'group' }, h('span', { class: `label${color ? ' named' : ''}`, title: label, ...(color ? { color } : {}) }, label), h('span', { class: 'buttons' }, actions.map(a => actionButton(target, a)))),
    pending && keyOf(pending.target) === keyOf(target) && actions.some(a => a.id === pending?.id) ? ask(target) : null,
  ]
const more = (key: string, count: number): Child => count > 0 && button(`more:${key}`, `${count} more`, () => { showAll = key; draw() }, { class: 'act' })
const heading = (title: string, facts: Child[]) => [h('div', { class: 'title' }, title), h('div', { class: 'facts' }, facts)]

const changesDetail = (r: Repo): Child => {
  const tree: Target = { kind: 'changes' }
  const shown = showAll === G.UNCOMMITTED ? r.changes : r.changes.slice(0, CHANGES_SHOWN)
  const color = (ch: Change) => (ch.code.includes('?') ? C.green : ch.code.includes('D') ? C.red : C.amber)
  return [
    heading(`Uncommitted changes (${r.changes.length})`, [r.branch ? `on ${r.branch}` : 'on a detached HEAD']),
    group('Working tree', null, tree, G.actionsFor(tree, r)),
    h('div', { class: 'files' }, shown.map((ch, i) => h('button', { key: `ch:${i}`, class: 'file', title: `Open ${ch.path}`, onClick: () => send({ type: 'change', index: i, path: ch.path }) }, h('span', { class: 'n', color: color(ch) }, ch.code), h('span', { class: 'path' }, ch.path))), more(G.UNCOMMITTED, r.changes.length - shown.length)),
  ]
}

const commitDetail = (r: Repo, c: Commit, refs: Ref[]): Child => {
  const known = detail?.hash === c.hash ? detail : null
  const shown = known ? (showAll === c.hash ? known.files : known.files.slice(0, FILES_SHOWN)) : []
  const count = known?.files.length ?? 0
  const plural = `${count} ${count === 1 ? 'file' : 'files'}`
  const files: Child = known && h('div', { class: 'files' },
    h('div', { class: 'dim' }, known.against ? `differs from ${known.against.slice(0, 7)} in ${plural}` : `${plural} changed${c.parents.length > 1 ? ' against its first parent' : ''}`),
    shown.map((f, i) => h('button', { key: `f:${i}`, class: 'file', title: `Open the changes to ${f.path}`, onClick: () => send({ type: 'file', hash: c.hash, against: known.against, index: i }) },
      h('span', { class: 'n', color: C.green }, f.added === null ? 'bin' : `+${f.added}`), h('span', { class: 'n', color: C.red }, f.removed === null ? '' : `−${f.removed}`), h('span', { class: 'path' }, f.path))),
    more(c.hash, count - shown.length))
  if (c.stash) {
    const stash: Target = { kind: 'stash', name: c.stash }
    return [heading(c.subject, [h('span', { class: 'mono' }, c.hash), h('span', {}, fmtDate(c.at))]), group('Stash', null, stash, G.actionsFor(stash, r)), files]
  }
  // The message below its first line, which is the heading already.
  const rest = (known?.body ?? '').split('\n').slice(1).join('\n').trim()
  const target: Target = { kind: 'commit', hash: c.hash }
  const all = G.actionsFor(target, r)
  const on = r.branch ?? 'HEAD'
  const setMark = (hash: string | null) => { mark = hash; askDetail(); draw(); keep() }
  return [
    heading(c.subject, [h('span', { class: 'mono' }, c.hash), h('span', {}, c.author), h('span', {}, fmtDate(c.at))]),
    rest && h('div', { class: 'message' }, rest),
    group('Commit', null, target, all.filter(a => a.group === 'commit')),
    group(on, null, target, all.filter(a => a.group === 'current')),
    group(`Reset ${on}`, null, target, all.filter(a => a.group === 'reset')),
    h('div', { class: 'group' }, h('span', { class: 'label' }, 'Compare'), h('span', { class: 'buttons' }, mark === c.hash
      ? [h('span', { color: C.amber }, 'marked: open another commit to compare it with this one'), button('mark-clear', 'Clear mark', () => setMark(null), { class: 'act' })]
      : [button('mark', mark ? 'Mark this one instead' : 'Mark to compare', () => setMark(c.hash), { class: 'act' }), mark && button('mark-clear', 'Stop comparing', () => setMark(null), { class: 'act' })])),
    view.showWorktrees && r.worktrees.filter(w => w.head === c.hash).map(w => h('div', { class: 'group' },
      h('span', { class: 'label named', color: C.purple, title: w.name }, `⌂ ${w.name}`),
      h('span', { class: 'dim wrap' }, `worktree on ${w.branch ?? 'a detached HEAD'}${w.isLocked ? ', locked' : ''}${w.isPrunable ? ', its folder is gone' : ''}, ${w.path}`))),
    refs.map(x => { const t: Target = { kind: x.kind, name: x.name }; return group(refLabel(x), refColor(x.kind, x.name), t, G.actionsFor(t, r)) }),
    // Last: a long list would push what can be done here out of sight.
    files,
  ]
}

const askDetail = () => {
  const c = repo?.commits.find(x => x.hash === open)
  if (!c) return
  const against = mark && mark !== c.hash && !c.stash && repo?.commits.some(x => x.hash === mark) ? mark : null
  if (detail?.hash !== c.hash || detail.against !== against) send({ type: 'detail', hash: c.hash, against })
}
const toggle = (hash: string) => {
  open = open === hash ? null : hash
  cursor = hash
  pending = null
  showAll = ''
  if (detail && detail.hash !== open) detail = null
  askDetail()
  redraw()
  keep()
}

// ── The rows ─────────────────────────────────────────────────────────────────────────────────

type Drawn = { el: HTMLElement; line: HTMLElement; sig: string; card: HTMLElement | null; cardSig: string }
const drawn = new Map<string, Drawn>()
const idOf = (hash: string) => `c-${hash === G.UNCOMMITTED ? 'uncommitted' : hash}`

const draw = () => {
  const r = repo
  if (!r) {
    rowsEl.replaceChildren()
    drawn.clear()
    return refill(foot, none)
  }
  const now = Math.round(Date.now() / 1000)
  const width = list.clientWidth
  const isFinding = find.trim() !== ''
  // The uncommitted changes sit on top as a commit of their own, whose parent is HEAD.
  const all: Commit[] = r.changes.length > 0 && r.head && !view.branch
    ? [{ hash: G.UNCOMMITTED, parents: [r.head], author: '', at: now, subject: `Uncommitted changes (${r.changes.length})` }, ...r.commits] : r.commits
  rows = G.layout(all).filter(row => !isFinding || row.commit.hash === G.UNCOMMITTED || G.matches(row.commit, find))
  // A narrow tab gives the graph a third of itself at most: the lanes beyond it are cut off.
  const lanes = Math.min(16, G.lanesOf(rows), Math.max(4, Math.floor((width * 0.36 - 12) / G.LANE_W)))
  const graphPx = isFinding ? 20 : G.cellWidth(lanes)
  const body = Math.floor(width / CELL_PX)
  const cols = G.fitColumns('normal', body, Math.ceil(graphPx / CELL_PX))
  list.style.setProperty('--graph', `${graphPx}px`)
  const refsOf = new Map<string, Ref[]>()
  for (const x of r.refs) if (x.kind === 'head' || (x.kind === 'remote' ? view.showRemotes : view.showTags)) refsOf.set(x.hash, [...(refsOf.get(x.hash) ?? []), x])
  const trees = view.showWorktrees ? r.worktrees : []
  if (cursor && !rows.some(row => row.commit.hash === cursor)) cursor = null

  // What is at the top of the window stays there when rows come or go above it.
  const top = list.scrollTop
  const anchor = scrollTo === null && top > 0 ? [...rowsEl.children].find((el): el is HTMLElement => el instanceof HTMLElement && el.offsetTop + el.offsetHeight > top) : undefined
  const anchorAt = anchor ? anchor.offsetTop - top : 0

  const seen = new Set<string>()
  let at: ChildNode | null = rowsEl.firstChild
  for (const row of rows) {
    const c = row.commit
    const isOpen = open === c.hash
    seen.add(c.hash)
    const refs = refsOf.get(c.hash) ?? []
    const here = trees.filter(w => w.head === c.hash)
    const isDetached = c.hash === r.head && !r.branch
    const shown = refs.slice(0, G.namesThatFit(refs.map(x => x.name), (body - Math.ceil(graphPx / CELL_PX)) * 0.4))
    const svg = isFinding ? '' : G.cellSvg(row, lanes, { isHead: c.hash === r.head, isSelected: isOpen })
    const age = cols.age > 0 && c.hash !== G.UNCOMMITTED ? G.fmtAgo(now - c.at) : ''
    const sig = JSON.stringify([svg, row.color, shown.map(x => [x.kind, x.name]), refs.length, here.map(w => w.name), isDetached, r.branch, c.subject, age, cols, mark === c.hash, isOpen])
    let d = drawn.get(c.hash)
    if (!d) {
      const line = h('div', { class: 'row', role: 'option', id: idOf(c.hash) })
      line.addEventListener('click', () => { if (!String(getSelection())) toggle(c.hash) })
      d = { el: h('div', { class: 'item' }, line), line, sig: '', card: null, cardSig: '' }
      drawn.set(c.hash, d)
    }
    if (d.sig !== sig) {
      d.sig = sig
      const cell = h('span', { class: 'cell' })
      // The mod's own drawing: numbers and its own colours, nothing from the repository.
      if (isFinding) cell.append(h('span', { class: 'spot', color: G.laneColor(row.color) }, '●'))
      else cell.innerHTML = svg
      d.line.replaceChildren(
        cell,
        ...shown.map(x => h('span', { class: `ref${x.kind === 'head' && x.name === r.branch ? ' on' : ''}`, color: refColor(x.kind, x.name), title: `${x.kind === 'head' ? 'branch' : x.kind === 'remote' ? 'remote branch' : 'tag'} ${x.name}` }, refLabel(x))),
        ...(refs.length > shown.length ? [h('span', { class: 'ref more', title: refs.slice(shown.length).map(x => x.name).join(', ') }, `+${refs.length - shown.length}`)] : []),
        ...here.map(w => h('span', { class: 'ref', color: C.purple, title: w.path }, `⌂ ${w.name}`)),
        ...(isDetached ? [h('span', { class: 'ref on', color: C.green }, 'HEAD')] : []),
        h('span', { class: `subject${c.hash === G.UNCOMMITTED || c.stash ? ' quiet' : ''}`, title: c.subject }, mark === c.hash ? h('span', { color: C.amber }, '⇄ ') : '', c.subject),
      )
      const column = (name: string, cells: number, text: string) => { if (cells > 0) { const el = h('span', { class: name, title: text }, text); el.style.width = `${cells * CELL_PX}px`; d?.line.append(el) } }
      column('author', cols.author, c.author)
      column('age', cols.age, age)
      column('hash', cols.commit, c.hash === G.UNCOMMITTED ? '' : c.hash.slice(0, 7))
    }
    d.line.classList.toggle('cursor', cursor === c.hash)
    d.line.setAttribute('aria-selected', String(cursor === c.hash))
    d.line.setAttribute('aria-expanded', String(isOpen))
    if (isOpen) {
      const p = pending && { ...pending, draft: '' }
      const cardSig = JSON.stringify([svg, isFinding, detail?.hash === c.hash ? detail : null, p, isBusy, showAll, mark, c.hash === G.UNCOMMITTED ? r.changes : null, r.branch, r.head, r.operation, r.remotes, r.defaults, r.refs, here])
      if (!d.card) { d.card = h('div', { class: 'card', role: 'group', 'aria-label': 'Commit details' }); d.el.append(d.card); d.cardSig = '' }
      if (d.cardSig !== cardSig) {
        d.cardSig = cardSig
        // The lines of the graph run on beside the open row.
        const rails = isFinding ? [] : row.after.slice(0, lanes).flatMap((l, i) => {
          if (!l) return []
          const rail = h('i', { class: 'rail' })
          rail.style.left = `${9 + i * G.LANE_W}px`
          rail.style.background = G.laneColor(l.color)
          return [rail]
        })
        refill(d.card, rails, c.hash === G.UNCOMMITTED ? changesDetail(r) : commitDetail(r, c, refs))
      }
    } else if (d.card) { d.card.remove(); d.card = null }
    if (at === d.el) at = at.nextSibling
    else rowsEl.insertBefore(d.el, at)
  }
  for (const [hash, d] of drawn) if (!seen.has(hash)) { d.el.remove(); drawn.delete(hash) }
  if (cursor) list.setAttribute('aria-activedescendant', idOf(cursor))
  else list.removeAttribute('aria-activedescendant')

  refill(foot,
    rows.length === 0 && `${isFinding ? 'No commit matches.' : 'No commits yet.'} `,
    r.hasMore ? button('older', isFinding ? `Look in older commits (${r.commits.length} read)` : 'Older commits', older, { class: 'act' })
      : rows.length > 20 && 'the oldest commit')

  if (scrollTo !== null) { list.scrollTop = scrollTo; scrollTo = null } else if (anchor?.isConnected) list.scrollTop = anchor.offsetTop - anchorAt
}

const older = () => {
  if (!repo?.hasMore || isLoading) return
  isLoading = true
  view = { ...view, limit: view.limit + PAGE }
  send({ type: 'view', view })
}

// ── What was said ────────────────────────────────────────────────────────────────────────────

let saidTimer: ReturnType<typeof setTimeout> | undefined
const say = (said: Said | null) => {
  clearTimeout(saidTimer)
  toast.classList.toggle('shown', said !== null)
  if (!said) return toast.replaceChildren()
  const [sign, color] = LOOK[said.level]
  toast.replaceChildren(h('span', { color }, sign), h('span', { class: 'said' }, h('span', { color }, said.title), said.text && h('span', { class: 'dim' }, said.text)), button('dismiss', 'dismiss', () => say(null), { class: 'act' }))
  if (SAID_MS[said.level] > 0) saidTimer = setTimeout(() => say(null), SAID_MS[said.level])
}

// ── Keys and scrolling ───────────────────────────────────────────────────────────────────────

const move = (by: number) => {
  if (rows.length === 0) return
  const now = rows.findIndex(row => row.commit.hash === cursor)
  const next = rows[now < 0 ? 0 : Math.max(0, Math.min(rows.length - 1, now + by))]
  if (!next) return
  cursor = next.commit.hash
  for (const [hash, d] of drawn) {
    d.line.classList.toggle('cursor', hash === cursor)
    d.line.setAttribute('aria-selected', String(hash === cursor))
  }
  list.setAttribute('aria-activedescendant', idOf(cursor))
  drawn.get(cursor)?.line.scrollIntoView({ block: 'nearest' })
  keep()
}
document.addEventListener('keydown', e => {
  const on = e.target
  const isField = on instanceof HTMLInputElement || on instanceof HTMLSelectElement
  // A key held down must not run on through a question into its answer.
  if (e.repeat && e.key === 'Enter') return e.preventDefault()
  if (e.key === 'Escape') {
    if (pending) cancel()
    else if (on === search) { if (search.value) { search.value = ''; find = ''; draw(); keep() } else list.focus({ preventScroll: true }) }
    else if (open) { toggle(open); list.focus({ preventScroll: true }) }
    return
  }
  if (e.metaKey || e.ctrlKey || e.altKey) return
  if (e.key === 'Enter' && on === search) { list.focus({ preventScroll: true }); return move(0) }
  if (isField) return
  if (e.key === '/') { e.preventDefault(); search.focus(); search.select() }
  else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); list.focus({ preventScroll: true }); move(e.key === 'ArrowDown' ? 1 : -1) }
  else if (e.key === 'Enter' && !(on instanceof HTMLButtonElement) && cursor) { e.preventDefault(); toggle(cursor) }
})

let saving: ReturnType<typeof setTimeout> | undefined
list.addEventListener('scroll', () => {
  if (find.trim() === '' && list.scrollHeight - list.scrollTop - list.clientHeight < READ_AHEAD_PX) older()
  clearTimeout(saving)
  saving = setTimeout(keep, 250)
}, { passive: true })

let lastWidth = 0
new ResizeObserver(() => {
  if (list.clientWidth === lastWidth) return
  lastWidth = list.clientWidth
  draw()
}).observe(list)
// The ages count on.
setInterval(() => { if (!document.hidden) draw() }, 60_000)

onMessage<ToGraph>(m => {
  if (m.type === 'repo') {
    const isOther = repo !== null && repo.root !== m.repo.root
    repo = m.repo
    view = m.view
    none = ''
    isLoading = false
    if (isOther) { open = cursor = mark = null; detail = null; pending = null }
    // What was asked about is gone: the question goes with it.
    if (pending && !G.actionsFor(pending.target, repo).some(a => a.id === pending?.id)) pending = null
    if (open && open !== G.UNCOMMITTED && !repo.commits.some(c => c.hash === open)) { open = null; detail = null }
    askDetail()
    redraw()
    keep()
  } else if (m.type === 'detail') {
    if (m.detail.hash === open) { detail = m.detail; draw() }
  } else if (m.type === 'said') say(m.said)
  else if (m.type === 'busy') { isBusy = m.isBusy; redraw() }
  else if (m.type === 'none') { repo = null; none = m.text; isLoading = false; redraw() }
})
send({ type: 'ready', root: kept.root ?? '', view })
list.focus({ preventScroll: true })
