import { agentDisplayName, type PodAgent, type PodWorkspace } from '../protocol'

export type FilterState = 'all' | 'needs' | 'working' | 'done'
export type Filter = { query: string; workspace: string; state: FilterState }
export const needs = (a: PodAgent) => a.state === 'blocked' || a.state === 'waiting'
export const workspaceName = (ws?: PodWorkspace) => ws ? [ws.project !== ws.name ? ws.project : null, ws.name].filter(Boolean).join(' / ') : 'Unknown workspace'
export const agentName = agentDisplayName
export function matches(a: PodAgent, ws: PodWorkspace | undefined, filter: Filter): boolean {
  if (filter.workspace && a.workspaceId !== filter.workspace) return false
  if (filter.state !== 'all' && (filter.state === 'needs' ? !needs(a) : a.state !== filter.state)) return false
  const text = [a.title, a.agent, a.task, ws?.name, ws?.project, ws?.branch].filter(Boolean).join(' ').toLocaleLowerCase()
  return filter.query.trim().toLocaleLowerCase().split(/\s+/).every(part => text.includes(part))
}
export function sortAgents(agents: PodAgent[]): PodAgent[] {
  const priority = (a: PodAgent) => needs(a) ? 0 : a.state === 'working' ? 1 : 2
  return [...agents].sort((a, b) => priority(a) - priority(b) || b.since - a.since || agentName(a).localeCompare(agentName(b)))
}
