// The agent overview, compact navigator and project map share live workspace/agent data.
import { providerLabel, type PodAgent, type PodState } from '../protocol'
import { startDemo } from './demo'
import { ago, Pod, stateWord } from './pod'
import { agentName, matches, needs, sortAgents, workspaceName, type Filter, type FilterState } from './navigator'
import { ProjectMapView } from './project-map'
import { OverviewView } from './overview'

const mode = document.getElementById('mode') as HTMLButtonElement
const modeLabel = document.getElementById('mode-label')!
const connectionDot = document.getElementById('connection-dot')!
const clearFiltersButton = document.getElementById('clear-filters') as HTMLButtonElement
const search = document.getElementById('search') as HTMLInputElement
const workspace = document.getElementById('workspace') as HTMLSelectElement
const list = document.getElementById('list')!
const notice = document.getElementById('notice')!
const connection = document.getElementById('connection')!
const immersiveButton = document.getElementById('immersive')!
const leaveImmersive = document.getElementById('leave-immersive')!
const filter: Filter = { query: '', workspace: '', state: 'all' }
// 'ocean' is retained as the stored key so existing preferred-view settings migrate.
type View = 'ocean' | 'list' | 'map'
let view: View = 'ocean'
let settingsRead = false
let userChoseView = false
let lastList = ''
let lastWorkspaceOptions = ''
let navigating = false
const pod = new Pod()
const projectMap = new ProjectMapView(()=>({workspaces:pod.allWorkspaces.map(w=>({...w,local:true})),agents:pod.allAgents,showToolDetail:pod.showToolDetail}))

let demo = false
let stopDemo: (() => void) | null = null
let loading = true
let problem: string | null = null

const overview=new OverviewView(key=>void navigate(key),id=>{projectMap.selectWorkspace(id);setView('map')},clearFilters)

// ---- data ----------------------------------------------------------------------------------

let refreshTimer: ReturnType<typeof setTimeout> | null = null
let refreshing = false
let refreshAgain = false

async function refresh(): Promise<void> {
  if (demo) return
  if (refreshing) {
    refreshAgain = true
    return
  }
  refreshing = true
  try {
    const snapshot = await orca.plugin.request('pod.snapshot', undefined, { timeoutMs: 20000 })
    if (!demo) pod.setData(snapshot.workspaces, snapshot.agents)
    problem = null
  } catch (error) {
    const code = (error as { code?: string }).code
    problem =
      code === 'consent_required'
        ? 'Agent Pod needs your approval in Settings → Plugins.'
        : `Could not read your agents (${code ?? (error as Error).message}).`
  } finally {
    loading = false
    refreshing = false
    updateNavigator()
    if (refreshAgain) {
      refreshAgain = false
      scheduleRefresh(300)
    }
  }
}

function scheduleRefresh(delay = 700): void {
  if (demo) return
  if (refreshTimer) clearTimeout(refreshTimer)
  refreshTimer = setTimeout(() => {
    refreshTimer = null
    void refresh()
  }, delay)
}

async function applySettings(): Promise<void> {
  let values: Record<string, unknown> = {}
  try {
    values = await orca.settings.get()
  } catch {
    // Without settings the defaults stand.
  }
  pod.showToolDetail = values.showToolDetail !== false
  const initial = !settingsRead
  settingsRead = true
  const preferred = values.preferredView
  const wantDemo = values.demo === true
  if (wantDemo === demo && !loading) return
  demo = wantDemo
  modeLabel.textContent = demo ? 'Back to live' : 'Try demo'
  mode.title = demo ? 'Return to real agents' : 'Preview with simulated agents'
  mode.setAttribute('aria-pressed', String(demo))
  stopDemo?.()
  stopDemo = null
  pod.clear()
  overview.reset()
  projectMap.setDemo(demo)
  filter.workspace = ''
  workspace.value = ''
  if (demo) {
    loading = false
    problem = null
    stopDemo = startDemo(pod)
    if(initial&&!userChoseView)setView(preferred==='list'||preferred==='map'?preferred:'ocean',false)
    updateNavigator()
  } else {
    loading = true
    if(initial&&!userChoseView)setView(preferred==='list'||preferred==='map'?preferred:'ocean',false)
    await refresh()
  }
}

orca.on('agent.status.changed', (event) => {
  if (demo) return
  const state = event.state as PodState
  const since = event.mainAgent?.stateStartedAt ?? event.receivedAt
  const agent = event.terminalId ? pod.agent(event.terminalId) : event.sessionId ? pod.allAgents.find(a => a.sessionId === event.sessionId) : undefined
  if (!agent || !pod.setState(agent.key, state, since)) scheduleRefresh()
  updateNavigator()
})
orca.on('workspace.changed', event => { if(event.context?.workspaceId)projectMap.setFocused(event.context.workspaceId);scheduleRefresh() })
orca.on('workspace.created', () => scheduleRefresh())
orca.on('workspace.removed', () => scheduleRefresh())
orca.plugin.on('pod.tools', ({ calls }) => {
  if (demo) return
  let unknown = false
  for (const call of calls) if (!pod.toolCall(call)) unknown = true
  if (unknown) scheduleRefresh()
  updateNavigator()
})
mode.addEventListener('click', async () => {
  try {
    await orca.settings.set('demo', !demo)
    await applySettings()
  } catch (error) {
    problem = `Could not change mode: ${(error as Error).message}`
  }
})
orca.settings.onDidChange(() => void applySettings())
// A slow safety net for agents that end without an event.
setInterval(() => {
  if (!document.hidden) scheduleRefresh(0)
}, 90_000)
document.addEventListener('visibilitychange', () => {
  if (!document.hidden) scheduleRefresh(0)
})

// ---- navigator ----------------------------------------------------------------------------
function span(text: string, cls = ''): HTMLSpanElement {
  const el = document.createElement('span'); el.textContent = text; el.className = cls; return el
}
function setNotice(text: string): void { notice.textContent = text }
function stateClass(a: PodAgent): string { return needs(a) ? 'needs' : a.state }
function visibleAgents(): PodAgent[] {
  return sortAgents(pod.allAgents.filter(a => matches(a, pod.workspaceOf(a.workspaceId), filter)))
}
async function navigate(key: string): Promise<void> {
  if (navigating) return
  const a = pod.agent(key)
  if (!a) return
  if (demo) { setNotice(`${agentName(a)} · ${stateWord(a.state)} · ${workspaceName(pod.workspaceOf(a.workspaceId))} (demo only)`); return }
  navigating = true
  setNotice(`Opening ${agentName(a)}…`)
  try {
    let result = await orca.plugin.request('pod.navigate', { key })
    if (result.opened === 'missing') { await refresh(); result = await orca.plugin.request('pod.navigate', { key }) }
    setNotice(result.opened === 'terminal' ? `Focused ${agentName(a)}` : result.opened === 'workspace' ? `Opened ${workspaceName(pod.workspaceOf(a.workspaceId))} · Select the native chat in its sidebar.` : 'That agent is no longer available.')
  } catch (error) { setNotice(`Could not open agent: ${(error as Error).message}`) }
  finally { navigating = false }
}
const hints: Record<View,string> = {
  ocean:'Observed agents, subagents and tasks · Refreshes live',
  list:'Select an agent to open its workspace or terminal',
  map:'Read-only PLAN.md · Refreshes automatically'
}
function setView(next: View, remember = true): void {
  const changed = next !== view
  view = next
  if(remember){userChoseView=true;if(changed)void orca.settings.set('preferredView',next).catch(()=>{})}
  setNotice(hints[next])
  list.hidden = next !== 'list'
  if(next==='ocean')overview.show();else overview.hide()
  document.body.classList.toggle('map-view',next==='map')
  if(next==='map')projectMap.show();else projectMap.hide()
  document.querySelectorAll<HTMLButtonElement>('[data-view]').forEach(b => b.setAttribute('aria-pressed', String(b.dataset.view === next)))
  updateNavigator()
}
function empty(parent: HTMLElement, title: string, text: string, reset = false): void {
  const e = document.createElement('div'); e.className = 'empty'
  const heading=document.createElement('strong');heading.textContent=title;e.append(heading,span(text))
  if(reset){const b=document.createElement('button');b.textContent='Clear filters';b.addEventListener('click',clearFilters);e.append(b)}
  parent.replaceChildren(e)
}
function clearFilters(): void {
  filter.query='';filter.workspace='';filter.state='all';search.value='';workspace.value=''
  document.querySelectorAll<HTMLButtonElement>('[data-state]').forEach(b=>b.setAttribute('aria-pressed',String(b.dataset.state==='all')))
  updateNavigator()
}
clearFiltersButton.addEventListener('click',clearFilters)
function updateNavigator(): void {
  const agents = pod.allAgents, workspaces = pod.allWorkspaces
  const options = JSON.stringify(workspaces.map(w => [w.id, workspaceName(w)]))
  if (options !== lastWorkspaceOptions) {
    lastWorkspaceOptions = options
    workspace.replaceChildren(new Option('All workspaces', ''))
    for (const ws of [...workspaces].sort((a,b) => workspaceName(a).localeCompare(workspaceName(b)))) workspace.add(new Option(workspaceName(ws), ws.id))
    if (!workspaces.some(w => w.id === filter.workspace)) filter.workspace = ''
    workspace.value = filter.workspace
  }
  const base = agents.filter(a => matches(a, pod.workspaceOf(a.workspaceId), { ...filter, state: 'all' }))
  for (const [id, count] of Object.entries({ all:base.length, needs:base.filter(needs).length, working:base.filter(a=>a.state==='working').length, done:base.filter(a=>a.state==='done').length })) {
    document.getElementById(`count-${id}`)!.textContent = String(count)
  }
  const connectionText=demo ? `Demo · ${agents.length} agents` : loading ? 'Connecting…' : problem ? 'Connection issue' : `Live · ${agents.length} ${agents.length===1?'agent':'agents'} · ${workspaces.length} ${workspaces.length===1?'workspace':'workspaces'}`
  if(connection.textContent!==connectionText)connection.textContent=connectionText
  connectionDot.className=`connection-dot ${demo?'demo':problem?'error':loading?'':'live'}`
  const visible = visibleAgents()
  const filterActive = !!(filter.query.trim() || filter.workspace || filter.state !== 'all')
  clearFiltersButton.hidden=!filterActive
  overview.update({agents:visible,workspaces,demo,loading,problem,filterActive,showToolDetail:pod.showToolDetail})
  if (view === 'list') {
    const signature = JSON.stringify(visible.map(a => [a.key,a.state,a.since,a.title,a.task,a.tools.at(-1)?.at, pod.showToolDetail])) + options + (problem ?? '') + String(loading) + String(filterActive) + Math.floor(Date.now()/60000)
    if (signature !== lastList) {
      lastList = signature
      const focused = (document.activeElement as HTMLElement | null)?.dataset.key
      if (!visible.length) empty(list, problem ? 'Connection issue' : loading ? 'Connecting…' : filterActive ? 'No matching agents' : 'No agents yet', problem ?? (loading ? 'Reading your Orca workspaces.' : filterActive ? 'Try a different search or clear your filters.' : 'Start an agent in Orca, or preview the demo.'), filterActive)
      else {
        const groups = new Map<string, PodAgent[]>()
        for (const a of visible) { const members = groups.get(a.workspaceId) ?? []; members.push(a); groups.set(a.workspaceId,members) }
        const frag = document.createDocumentFragment()
        const lead=document.createElement('div');lead.className='section-lead';lead.append(span('Workspace agents','section-title'),span(`${visible.length} ${visible.length===1?'agent':'agents'} · ${groups.size} ${groups.size===1?'workspace':'workspaces'} · Attention first`,'sub'));frag.append(lead)
        for (const [id, members] of groups) {
          const group = document.createElement('section'); group.className = 'group'
          const heading=span('', 'group-title');heading.append(span(workspaceName(pod.workspaceOf(id))),span(String(members.length),'group-count'));group.append(heading)
          const rows=document.createElement('div');rows.className='group-rows'
          for (const a of members) {
            const row = document.createElement('button'); row.className = `row ${needs(a)?'needs-row':''}`; row.dataset.key = a.key
            row.setAttribute('aria-label', `${agentName(a)}, ${stateWord(a.state)}, ${workspaceName(pod.workspaceOf(id))}. ${a.terminalId ? 'Open agent' : 'Open workspace'}`)
            const dot = span('', `dot ${stateClass(a)}`); dot.setAttribute('aria-hidden','true')
            const labels = span('', 'name'); labels.textContent = agentName(a);labels.title=agentName(a)
            const tool = a.tools.at(-1); labels.append(span([providerLabel(a.agent), a.task && a.task!==a.title ? a.task : null, tool ? `${tool.tool}${pod.showToolDetail && tool.detail ? ` ${tool.detail}` : ''}` : null, ago(a.since,Date.now())].filter(Boolean).join(' · ') || 'Agent', 'meta'))
            const end=span('', 'row-end');const state=needs(a)?'Needs you':a.state==='working'?'Working':'Done';end.append(span(state,`state-pill ${stateClass(a)}`),span('›','row-arrow'));row.append(dot,labels,end);row.addEventListener('click',()=>void navigate(a.key));rows.append(row)
          }
          group.append(rows);frag.append(group)
        }
        list.replaceChildren(frag)
        if (focused) Array.from(list.querySelectorAll<HTMLButtonElement>('[data-key]')).find(el=>el.dataset.key===focused)?.focus({ preventScroll:true })
      }
    }
  }
}
search.addEventListener('input', () => { filter.query = search.value; updateNavigator() })
workspace.addEventListener('change', () => { filter.workspace = workspace.value; updateNavigator() })
document.querySelectorAll<HTMLButtonElement>('[data-state]').forEach(button=>button.addEventListener('click',()=>{
  filter.state=button.dataset.state as FilterState
  document.querySelectorAll<HTMLButtonElement>('[data-state]').forEach(b=>b.setAttribute('aria-pressed',String(b===button)))
  updateNavigator()
}))
document.querySelectorAll<HTMLButtonElement>('[data-view]').forEach(b=>b.addEventListener('click',()=>setView(b.dataset.view as typeof view)))
function exitImmersive(): void { document.body.classList.remove('immersive'); if (document.fullscreenElement) void document.exitFullscreen().catch(()=>{}); immersiveButton.focus() }
immersiveButton.addEventListener('click',()=>{
  document.body.classList.add('immersive')
  if (document.fullscreenEnabled) void document.documentElement.requestFullscreen().catch(()=>{})
})
leaveImmersive.addEventListener('click',exitImmersive)
document.addEventListener('fullscreenchange',()=>{ if(!document.fullscreenElement) exitImmersive() })
document.addEventListener('keydown',e=>{
  if (e.key==='Escape' && document.body.classList.contains('immersive')) { exitImmersive(); return }
  if (e.target instanceof HTMLInputElement || e.target instanceof HTMLSelectElement || e.metaKey || e.ctrlKey || e.altKey) return
  if (e.key==='/' && view!=='map') { e.preventDefault(); search.focus() }
  if (e.key==='1') setView('ocean')
  if (e.key==='2') setView('list')
  if (e.key==='3') setView('map')
})
setInterval(updateNavigator, 1000)

// The + menu creates an untitled .agentpod document. It is only a host for the
// dashboard: acknowledge the document for Orca's editor lifecycle, never apply edits.
if(orca.document){document.body.classList.add('center-tab');void orca.document.get().catch(()=>{})}
void applySettings()
