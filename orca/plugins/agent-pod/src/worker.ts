// The plugin's worker. It sees what a panel cannot: every workspace's agents (not only the
// focused one) and each tool call an agent finishes, through the observe-only agent.tool.after
// hook, so agents never wait on it. A save or an idle stop drops its memory; the newest tool
// calls are only a nicety, so they are not stored.
import type { OrcaWorkerApi } from 'orca/worker'
import type { MapWorkspace, ProjectMapSnapshot, OverviewSnapshot, WorkspaceOverview, PodAgent, PodSnapshot, PodState, PodWorkspace, ToolCall } from './protocol'
import { shortToolName, toolDetail } from './tools'
import { PlanReader } from './project-map/reader'
import { ProjectMapTracker } from './project-map/tracker'
import { UNPLANNED_AREA } from './project-map/core'
import { OverviewTracker } from './overview/observations'
import { readExecutionMetrics } from './overview/execution'

const TOOLS_PER_AGENT = 20
const FLUSH_MS = 400
const CONCURRENCY = 4

type WorkspaceRow = {
  id: string
  name: string
  project?: string | null
  branch: string | null
  path: string
  hostId: string | null
  status?: { terminalCount: number }
}

function isPodState(value: unknown): value is PodState {
  return value === 'working' || value === 'blocked' || value === 'waiting' || value === 'done'
}

async function listWorkspaces(orca: OrcaWorkerApi): Promise<WorkspaceRow[]> {
  try {
    const { workspaces } = await orca.host.call('workspace.list', { includeStatus: true })
    return workspaces
  } catch (error) {
    // An Orca before host API 1.7 refuses includeStatus.
    if ((error as { code?: string }).code !== 'invalid_params') throw error
    const { workspaces } = await orca.host.call('workspace.list')
    return workspaces
  }
}

async function mapLimit<T, R>(items: T[], limit: number, fn: (item: T) => Promise<R>): Promise<R[]> {
  const results: R[] = new Array(items.length)
  let next = 0
  async function run(): Promise<void> {
    while (next < items.length) {
      const index = next++
      results[index] = await fn(items[index])
    }
  }
  await Promise.all(Array.from({ length: Math.min(limit, items.length) }, run))
  return results
}

export default function activate(orca: OrcaWorkerApi): void {
  const recent = new Map<string, ToolCall[]>()
  let knownAgents = new Map<string, PodAgent>()
  let knownRows = new Map<string, WorkspaceRow>()
  const tracker = new ProjectMapTracker()
  const overview = new OverviewTracker()
  const plans = new PlanReader()
  const workspace = (row: WorkspaceRow): PodWorkspace => ({ id:row.id,name:row.name,project:row.project??null,branch:row.branch })
  const local = (row:WorkspaceRow) => (!row.hostId || row.hostId === 'local') && typeof row.path === 'string' && row.path.startsWith('/')
  async function agentsIn(row: WorkspaceRow): Promise<PodAgent[]> {
    const { agents } = await orca.host.call('agents.list', { workspaceId: row.id })
    return agents.map((agent,index):PodAgent=>({
      key: agent.terminalId ?? (agent.sessionId ? `${row.id}:${agent.sessionId}` : `${row.id}#${index}`),
      ...(agent.sessionId ? { sessionId: agent.sessionId } : {}), terminalId:agent.terminalId,
      workspaceId:row.id,title:agent.title,agent:agent.agent,state:isPodState(agent.state)?agent.state:'working',
      since:agent.stateStartedAt,task:agent.task?.title??null,tools:agent.terminalId?(recent.get(agent.terminalId)??[]):[]
    }))
  }
  async function rows():Promise<WorkspaceRow[]> {const all=await listWorkspaces(orca);knownRows=new Map(all.map(w=>[w.id,w]));return all}
  // Observe the start only, never alter, deny or wait for filesystem/Git work in this hook.
  orca.hooks.on('agent.tool.before', event=>{tracker.before(event);overview.before(event)})
  let pending: ToolCall[] = []
  let flushTimer: ReturnType<typeof setTimeout> | null = null

  function flush(): void {
    flushTimer = null
    if (pending.length === 0) return
    const calls = pending
    pending = []
    orca.panels.post('pod.tools', { calls })
  }

  orca.hooks.on('agent.tool.after', (event) => {
    tracker.after(event)
    overview.after(event)
    const call: ToolCall = {
      terminalId: event.terminalId ?? null,
      workspaceId: event.workspaceId,
      agent: event.agent,
      tool: shortToolName(event.tool),
      detail: toolDetail(event.input),
      at: Date.now()
    }
    if (call.terminalId) {
      const list = recent.get(call.terminalId) ?? []
      list.push(call)
      recent.set(call.terminalId, list.slice(-TOOLS_PER_AGENT))
    }
    pending.push(call)
    // Batched so a busy pod stays well under the 200 posts per 10 s a worker may send.
    if (!flushTimer) flushTimer = setTimeout(flush, FLUSH_MS)
  })

  orca.panels.handle('pod.snapshot', async (): Promise<PodSnapshot> => {
    const all = await rows()
    // Query every workspace, including those with no terminal count.
    const candidates = all

    const perWorkspace = await mapLimit(candidates, CONCURRENCY, async (row) => {
      try {
        return await agentsIn(row)
      } catch (error) {
        orca.log(`agents.list ${row.id}: ${(error as Error).message}`)
        return []
      }
    })

    const agents = perWorkspace.flat()
    const withAgents = new Set(agents.map((agent) => agent.workspaceId))
    const workspaces: PodWorkspace[] = candidates
      .filter((row) => withAgents.has(row.id))
      .map(workspace)
    knownAgents = new Map(agents.map((agent) => [agent.key, agent]))
    return { workspaces, agents, at: Date.now() }
  })

  orca.panels.handle('pod.map.workspaces', async ():Promise<MapWorkspace[]> => (await rows()).map(row=>({...workspace(row),local:local(row)})))
  orca.panels.handle('pod.map.read',async ({workspaceId}):Promise<ProjectMapSnapshot>=>{
    const empty=(status:ProjectMapSnapshot['status'],note:string):ProjectMapSnapshot=>({workspaceId,status,note,areas:[],stats:{},agents:[],tasks:[],problems:[],at:Date.now()})
    const row=knownRows.get(workspaceId) ?? (await rows()).find(w=>w.id===workspaceId)
    if(!row)return empty('unavailable','Workspace is no longer available.')
    if(!local(row))return empty('unavailable','The remote workspace plan cannot be read by this local plugin worker.')
    const plan=await plans.read(row.path)
    if(plan.status!=='ready')return {...empty(plan.status,plan.note??'No plan'),problems:plan.problems}
    let agents:PodAgent[]=[]
    try{agents=await agentsIn(row)}catch{agents=[...knownAgents.values()].filter(a=>a.workspaceId===workspaceId)}
    const state=tracker.snapshot(plan.root,workspaceId,plan.areas,agents)
    // An untracked file found by a tool gets a card even if Git has not seen it yet.
    if(state.unplanned && !plan.areas.some(a=>a.path===UNPLANNED_AREA))plan.areas.push({path:UNPLANNED_AREA,title:'Unplanned files',files:0})
    // The bridge accepts strict JSON (not undefined properties or null-prototype objects).
    return JSON.parse(JSON.stringify({workspaceId,status:'ready',areas:plan.areas,stats:state.stats,agents:state.agents,tasks:state.tasks,problems:plan.problems,at:Date.now()})) as ProjectMapSnapshot
  })

  // Read plan summaries only for the visible, known workspaces. Other agent details come
  // from the bounded in-memory observation log and require no filesystem reads.
  const briefCache=new Map<string,{at:number;brief:WorkspaceOverview}>()
  async function brief(workspaceId:string):Promise<WorkspaceOverview>{
    const blank:WorkspaceOverview={workspaceId,status:'unavailable',done:0,total:0,working:0,blocked:0,preview:[]}
    const row=knownRows.get(workspaceId);if(!row||!local(row))return blank
    const cached=briefCache.get(workspaceId);if(cached&&Date.now()-cached.at<7000)return cached.brief
    const plan=await plans.read(row.path),result:WorkspaceOverview={...blank,status:plan.status}
    if(plan.status==='ready'){
      for(const area of plan.areas){const t=area.tasks;if(t){result.done+=t.done;result.total+=t.total;result.working+=t.working;result.blocked+=t.stuck}}
      const all=plan.areas.flatMap(area=>(area.taskList??[]).flatMap(task=>task.state==='done'?[]:[{component:area.title??area.path,title:task.text,state:task.state}]))
      const rank=(state:string)=>state==='stuck'?0:state==='working'?1:2
      result.preview=all.sort((a,b)=>rank(a.state)-rank(b.state)).slice(0,4)
    }
    briefCache.set(workspaceId,{at:Date.now(),brief:result});if(briefCache.size>64)briefCache.delete(briefCache.keys().next().value!)
    return result
  }
  orca.panels.handle('pod.overview.read',async ({workspaceIds}):Promise<OverviewSnapshot>=>{
    const ids=[...new Set(workspaceIds)].filter(id=>knownRows.has(id)).slice(0,16)
    return {agents:overview.snapshot([...knownAgents.values()]),workspaces:await mapLimit(ids,4,brief),execution:await readExecutionMetrics(),at:Date.now()}
  })

  // Direct user interaction only: use the most recent snapshot, never accept arbitrary targets.
  orca.panels.handle('pod.navigate', async ({ key }) => {
    const agent = knownAgents.get(key)
    if (!agent) return { opened: 'missing' as const }
    if (agent.terminalId) {
      try {
        const { focused } = await orca.host.call('terminal.focus', { terminalId: agent.terminalId })
        if (focused) return { opened: 'terminal' as const }
      } catch (error) {
        orca.log(`terminal.focus: ${(error as Error).message}`)
      }
    }
    // Orca currently doesn't expose a native-chat focus method. Opening its workspace is safe
    // and avoids accidentally launching or resuming a new agent instead.
    await orca.host.call('workspace.open', { workspaceId: agent.workspaceId })
    return { opened: 'workspace' as const }
  })
}

export function deactivate(): void {}
