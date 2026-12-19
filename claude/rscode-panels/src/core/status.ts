// The status bar's items as plain values: what each says, its colour and its tooltip.

import { band as B } from './mods.ts'
import type { Agent, Limit, Task } from './mods.ts'
import { LIVE_MS } from './sessions.ts'
import type { Band } from './sessions.ts'

export const AMBER = '#e0af68'
export const RED = '#f7768e'
export type ItemId = 'session' | 'agents' | 'context' | 'fiveHour' | 'week' | 'cost'
/** `color` null is the status bar's own; `tooltip` is Markdown with every value escaped. */
export type Item = { id: ItemId; text: string; color: string | null; tooltip: string }

/** Text that Markdown shows as it is: no link, picture, icon or HTML can be made from a value. */
export const md = (text: string) => text.replace(/[\u0000-\u001f\u007f-\u009f]+/g, ' ').replace(/[\\`*_{}[\]()#+\-.!|~$<>&:]/g, c => (c === '<' ? '&lt;' : c === '>' ? '&gt;' : c === '&' ? '&amp;' : `\\${c}`))

const heat = (pct: number) => ({ ok: null, warn: AMBER, high: RED })[B.levelOf(pct)]
const lines = (...of: (string | false | null)[]) => of.filter(Boolean).join('  \n')

const limitItem = (id: 'fiveHour' | 'week', short: string, kind: string, limits: readonly Limit[], now: number, readAt: number | null): Item[] => {
  const l = limits.find(x => x.kind === kind)
  if (!l) return []
  const resets = l.resetsAt ? Date.parse(l.resetsAt) : NaN
  const left = Number.isFinite(resets) ? B.fmtUntil(resets - now) : ''
  return [{
    id, text: `${short} ${Math.round(l.pct)}%`, color: heat(l.pct),
    tooltip: lines(`**${md(B.limitLabel(kind))}** ${Math.round(l.pct)}% used`, left ? `resets in ${md(left)}` : 'reset time unknown', readAt !== null && `last read ${md(B.fmtUntil(Math.max(1, now - readAt)))} ago; no session is running here`),
  }]
}

const since = (x: { startedAt: number | null }, now: number) => (x.startedAt === null ? '' : `, ${md(B.fmtSeconds(Math.max(0, Math.round((now - x.startedAt) / 1000))))}`)
const agentsItem = (agents: readonly Agent[], tasks: readonly Task[], now: number): Item[] => {
  const a = agents.filter(x => x.status === 'running')
  const t = tasks.filter(x => x.status === 'running')
  if (a.length + t.length === 0) return []
  return [{
    id: 'agents', text: [a.length > 0 ? `A ${a.length}` : '', t.length > 0 ? `T ${t.length}` : ''].filter(Boolean).join('  '), color: null,
    tooltip: [
      a.length > 0 ? `**${md(B.plural(a.length, 'agent'))} running**\n\n${a.map(x => `- ${md(x.name)}: ${md(x.tool ?? 'thinking')}${since(x, now)}`).join('\n')}` : '',
      t.length > 0 ? `**${md(B.plural(t.length, 'background task'))}**\n\n${t.map(x => `- ${md(x.kind)}: ${md(x.label)}${since(x, now)}`).join('\n')}` : '',
    ].filter(Boolean).join('\n\n'),
  }]
}

/** The items to show, left to right. Without a live session only the plan limits stay, as last read. */
export const statusItems = (session: Band | null, kept: { limits: Limit[]; at: number } | null, now: number): Item[] => {
  const isLive = session !== null && now - session.at <= LIVE_MS
  if (!isLive) {
    const limits = kept?.limits ?? []
    const at = kept?.at ?? now
    return [...limitItem('fiveHour', '5H', 'five_hour', limits, now, at), ...limitItem('week', 'WEEK', 'seven_day', limits, now, at)]
  }
  const u = session.usage
  const limits = u.limits.length > 0 ? u.limits : (kept?.limits ?? [])
  // The session's colour has a mark of its own: on a figure, a red one would read as a warning.
  const out: Item[] = session.tint
    ? [{ id: 'session', text: '$(circle-filled)', color: session.tint.hex, tooltip: `**Session colour** ${md(session.tint.name)}` }]
    : []
  out.push(...agentsItem(session.agents, session.tasks, now))
  if (u.pct !== null) {
    out.push({
      id: 'context', text: `CTX ${Math.round(u.pct)}%`, color: heat(u.pct),
      tooltip: lines(
        `**Context** ${Math.round(u.pct)}% used`,
        u.tokens !== null && `${md(B.fmtTokens(u.tokens))}${u.window !== null ? ` of ${md(B.fmtTokens(u.window))}` : ''} tokens${u.isEstimated ? ', an estimate until the first reply' : ''}`,
        session.last && `last turn ${md(B.fmtSeconds(session.last.seconds))}, ${md(B.plural(session.last.tools, 'tool'))}, ${md(B.plural(session.last.edits, 'edit'))}`,
      ),
    })
  }
  out.push(...limitItem('fiveHour', '5H', 'five_hour', limits, now, null), ...limitItem('week', 'WEEK', 'seven_day', limits, now, null))
  if (u.usd !== null) out.push({ id: 'cost', text: B.fmtUsd(u.usd), color: null, tooltip: `**Session cost** ${md(B.fmtUsd(u.usd))}` })
  return out
}
