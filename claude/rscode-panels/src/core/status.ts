// The status bar's items as plain values: what each says, its colour and its tooltip.

import { band as B } from './mods.ts'
import type { Agent, Limit, Task } from './mods.ts'
import { LIVE_MS } from './sessions.ts'
import type { Band } from './sessions.ts'

export const AMBER = '#e0af68'
export const RED = '#f7768e'
export type ItemId = 'session' | 'agents' | 'context' | 'fiveHour' | 'week' | 'cost'
/** Where each item sits. Left, higher is further left: the branch is 10000, problems 50, Git Graph
 *  and most extensions 1 or so. Right, higher is further left: these go first, before any other. */
export const PLACE = {
  afterBranch: 60, problemsAfter: 45, newClaude: 44, map: 43, beforeOthers: 42,
  session: 100_002, afterSession: 100_001, figures: 100_000, afterFigures: 99_000,
} as const

/** `color` null is the status bar's own; `tooltip` is Markdown with every value escaped, or in a code block. */
export type Item = { id: ItemId; text: string; color: string | null; tooltip: string }

/** Text that Markdown shows as it is: no link, picture, icon or HTML can be made from a value. */
export const md = (text: string) => text.replace(/[\u0000-\u001f\u007f-\u009f]+/g, ' ').replace(/[\\`*_{}[\]()#+\-.!|~$<>&:]/g, c => (c === '<' ? '&lt;' : c === '>' ? '&gt;' : c === '&' ? '&amp;' : `\\${c}`))

const heat = (pct: number) => ({ ok: null, warn: AMBER, high: RED })[B.levelOf(pct)]

/** A ten-step bar. */
export const meter = (pct: number) => {
  const n = Math.max(0, Math.min(10, Math.round(pct / 10)))
  return '▰'.repeat(n) + '▱'.repeat(10 - n)
}

/** Text for inside a code block: nothing there can close it or break a line. */
const plain = (text: string) => text.replace(/[`\u0000-\u001f\u007f-\u009f]+/g, ' ')

/** When a limit resets: how long, and the clock time, with the day when it is not today. */
export const resetText = (resetsAt: string | null, now: number) => {
  const at = resetsAt ? Date.parse(resetsAt) : NaN
  if (!Number.isFinite(at)) return 'reset time unknown'
  const d = new Date(at)
  const time = d.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })
  const day = d.toDateString() === new Date(now).toDateString() ? '' : `${d.toLocaleDateString([], { weekday: 'short' })} `
  return `resets in ${B.fmtUntil(at - now)}, ${day}${time}`
}

const since = (x: { startedAt: number | null }, now: number) => (x.startedAt === null ? '' : `, ${md(B.fmtSeconds(Math.max(0, Math.round((now - x.startedAt) / 1000))))}`)

/** The hover card every Claude figure shares: the figures lined up, then the session around them. */
export const usageCard = (session: Band | null, limits: readonly Limit[], now: number, readAt: number | null) => {
  const u = session?.usage ?? null
  // RSCode's hover draws no tables: the figures are a block in the editor's font, lined up by hand.
  const rows: [string, string, string, string][] = []
  if (u?.pct != null) {
    const tokens = u.tokens !== null ? `${B.fmtTokens(u.tokens)}${u.window !== null ? ` of ${B.fmtTokens(u.window)}` : ''} tokens${u.isEstimated ? ', estimated' : ''}` : ''
    rows.push(['Context', meter(u.pct), `${Math.round(u.pct)}%`, tokens])
  }
  for (const l of limits) rows.push([B.limitLabel(l.kind), meter(l.pct), `${Math.round(l.pct)}%`, resetText(l.resetsAt, now)])
  if (u?.usd != null) rows.push(['Session cost', '', B.fmtUsd(u.usd), ''])
  const w = [0, 1, 2].map(i => Math.max(...rows.map(r => r[i]!.length)))
  const block = rows.map(([name, bar, value, note]) => plain(`${name.padEnd(w[0]!)}   ${bar.padEnd(w[1]!)}   ${value.padStart(w[2]!)}   ${note}`).trimEnd())
  const head = session
    ? `**Claude** · ${md(session.root.split('/').pop() ?? '')}${session.tint ? ` · ${md(session.tint.name)} session` : ''}`
    : '**Claude** · no session is running here'
  const parts = [head]
  if (rows.length) parts.push(['```text', ...block, '```'].join('\n'))
  if (session?.last) parts.push(`Last turn ${md(B.fmtSeconds(session.last.seconds))}, ${md(B.plural(session.last.tools, 'tool'))}, ${md(B.plural(session.last.edits, 'edit'))}`)
  const a = session?.agents.filter(x => x.status === 'running') ?? []
  const t = session?.tasks.filter(x => x.status === 'running') ?? []
  if (a.length) parts.push(`**${md(B.plural(a.length, 'agent'))} running**\n\n${a.map(x => `- ${md(x.name)}: ${md(x.tool ?? 'thinking')}${since(x, now)}`).join('\n')}`)
  if (t.length) parts.push(`**${md(B.plural(t.length, 'background task'))}**\n\n${t.map(x => `- ${md(x.kind)}: ${md(x.label)}${since(x, now)}`).join('\n')}`)
  if (readAt !== null) parts.push(`Last read ${md(B.fmtUntil(Math.max(1, now - readAt)))} ago`)
  return parts.join('\n\n')
}

const limitItem = (id: 'fiveHour' | 'week', short: string, kind: string, limits: readonly Limit[], card: string): Item[] => {
  const l = limits.find(x => x.kind === kind)
  return l ? [{ id, text: `${short} ${Math.round(l.pct)}%`, color: heat(l.pct), tooltip: card }] : []
}

const agentsItem = (agents: readonly Agent[], tasks: readonly Task[], card: string): Item[] => {
  const a = agents.filter(x => x.status === 'running').length
  const t = tasks.filter(x => x.status === 'running').length
  if (a + t === 0) return []
  return [{ id: 'agents', text: [a > 0 ? `A ${a}` : '', t > 0 ? `T ${t}` : ''].filter(Boolean).join('  '), color: null, tooltip: card }]
}

/** The items to show, left to right, all with the same card. Without a live session only the plan limits stay, as last read. */
export const statusItems = (session: Band | null, kept: { limits: Limit[]; at: number } | null, now: number): Item[] => {
  const isLive = session !== null && now - session.at <= LIVE_MS
  if (!isLive) {
    const limits = kept?.limits ?? []
    const card = usageCard(null, limits, now, kept?.at ?? now)
    return [...limitItem('fiveHour', '5H', 'five_hour', limits, card), ...limitItem('week', 'WEEK', 'seven_day', limits, card)]
  }
  const u = session.usage
  const limits = u.limits.length > 0 ? u.limits : (kept?.limits ?? [])
  const card = usageCard(session, limits, now, null)
  // The session's colour has a mark of its own: on a figure, a red one would read as a warning.
  const out: Item[] = session.tint ? [{ id: 'session', text: '$(circle-filled)', color: session.tint.hex, tooltip: card }] : []
  out.push(...agentsItem(session.agents, session.tasks, card))
  if (u.pct !== null) out.push({ id: 'context', text: `CTX ${Math.round(u.pct)}%`, color: heat(u.pct), tooltip: card })
  out.push(...limitItem('fiveHour', '5H', 'five_hour', limits, card), ...limitItem('week', 'WEEK', 'seven_day', limits, card))
  if (u.usd !== null) out.push({ id: 'cost', text: B.fmtUsd(u.usd), color: null, tooltip: card })
  return out
}
