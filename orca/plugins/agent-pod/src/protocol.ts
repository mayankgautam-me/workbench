import type { Area, AreaStat, MapAgent, MapTask } from './project-map/types'
import type { PlanProblem } from './project-map/core'
// The panel <-> worker contract, declared once: src/panel/main.ts and src/worker.ts both read it.

/** `blocked` and `waiting` both mean the agent needs a person. */
export type PodState = 'working' | 'blocked' | 'waiting' | 'done'

export type ToolCall = {
  terminalId: string | null
  workspaceId: string | null
  agent: string
  /** Short tool name: `Edit`, `Bash`, an MCP tool's own name. */
  tool: string
  /** A file name, command or pattern the call was about; null when nothing short fits. */
  detail: string | null
  at: number
}

export type PodAgent = {
  /** Stable id: the terminal id, or the workspace and position when Orca lists no terminal. */
  key: string
  terminalId: string | null
  sessionId?: string | null
  workspaceId: string
  title: string | null
  agent: string | null
  state: PodState
  since: number
  task: string | null
  tools: ToolCall[]
}

export const providerLabel = (provider: string | null): string => provider === 'opencode' ? 'OpenCode' : provider ? provider[0].toUpperCase() + provider.slice(1) : 'Agent'
export const agentDisplayName = (agent:PodAgent):string => agent.title || agent.task || providerLabel(agent.agent)

export type PodWorkspace = {
  id: string
  name: string
  project: string | null
  branch: string | null
}

export type PodSnapshot = {
  workspaces: PodWorkspace[]
  agents: PodAgent[]
  at: number
}

export type MapWorkspace = PodWorkspace & { local: boolean }
export type ProjectMapSnapshot = {
  workspaceId: string
  status: 'ready' | 'missing' | 'invalid' | 'unavailable'
  note?: string
  areas: Area[]
  stats: Record<string, AreaStat>
  agents: MapAgent[]
  tasks: MapTask[]
  problems: PlanProblem[]
  at: number
}

export type ObservedCall = { id:string; tool:string; detail:string|null; at:number; ended:number|null; state:'in-flight'|'returned'|'failed' }
export type DelegationState = 'requested'|'reported-running'|'reported-complete'|'returned'|'failed'|'stopped'|'reported-started'
export type ObservedDelegation = { id:string; label:string; childId:string|null; state:DelegationState; at:number; updated:number }
export type ReportedTask = { id:string; title:string; state:'todo'|'working'|'blocked'|'done'; source:'agent-plan'|'task-tool'; updated:number }
export type AgentOverview = { key:string; observed:number; calls:ObservedCall[]; delegations:ObservedDelegation[]; jobs:MapTask[]; tasks:ReportedTask[] }
export type PlanPreview = { component:string; title:string; state:'todo'|'working'|'stuck' }
export type WorkspaceOverview = { workspaceId:string; status:ProjectMapSnapshot['status']; done:number; total:number; working:number; blocked:number; preview:PlanPreview[] }
export type ExecutionEvent = 'session_start'|'session_end'|'turn_start'|'turn_end'|'tool_before'|'tool_after'|'tool_error'|'child_start'|'child_end'|'interrupt'
export type ExecutionMetrics = { provider:string; counts:Partial<Record<ExecutionEvent,number>>; at:number; last:ExecutionEvent|null }
export type OverviewSnapshot = { agents:AgentOverview[]; workspaces:WorkspaceOverview[]; execution?:ExecutionMetrics[]; at:number }

declare module 'orca'  {
  interface PluginRequests {
    /** Every workspace that has agents, with the agents and their newest tool calls. */
    'pod.snapshot': { output: PodSnapshot }
    'pod.overview.read': { input: { workspaceIds:string[] }; output:OverviewSnapshot }
    'pod.map.workspaces': { output: MapWorkspace[] }
    'pod.map.read': { input: { workspaceId: string }; output: ProjectMapSnapshot }
    'pod.navigate': { input: { key: string }; output: { opened: 'terminal' | 'workspace' | 'missing' } }
  }
  interface PluginPanelEvents {
    /** Tool calls agents finished since the last post, oldest first. */
    'pod.tools': { calls: ToolCall[] }
  }
}
