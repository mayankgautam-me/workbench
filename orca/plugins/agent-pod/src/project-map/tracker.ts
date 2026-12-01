// Orca adapter for the Workbench Claude Project Map. No provider-specific state is fabricated.
import { agentDisplayName, type PodAgent } from '../protocol'
import type { Area, AreaStat, MapAgent, MapTask } from './types'
import { commandArea, describeCall, isEdit, isFileTool, redact, resolveArea, taskStarted, taskEnd, toolPath, touchFile, UNPLANNED_AREA } from './core'

export type MapTool = { agent: string; workspaceId: string | null; terminalId?: string; tool: string; input: unknown; callId?: string; output?: unknown }
type Event = { agent: string; workspaceId: string | null; terminalId?: string; tool: string; callId?: string; args: Record<string, unknown>; at: number; ended?: number; ok?: boolean; background?: Pick<MapTask,'id'|'kind'|'what'> | null; stopped?: string; completion?: { id: string; status: MapTask['status'] } }
const LIMIT = 400
const safeArgs = (input: unknown): Record<string, unknown> => {
  if (typeof input === 'string') { const patch=/^\*\*\* (?:Update|Add|Delete) File:\s*(.+)$/m.exec(input.slice(0,200_000)); return patch?{file_path:patch[1].trim().slice(0,1000)}:{} }
  if (!input || typeof input !== 'object' || Array.isArray(input)) return {}
  const src = input as Record<string, unknown>, out: Record<string, unknown> = {}
  for (const k of ['file_path','notebook_path','path','command','cmd','pattern','description','task_id','shell_id','name']) {
    if (typeof src[k] === 'string') out[k] = k === 'command' || k === 'cmd' ? redact((src[k] as string).slice(0,2000)) : (src[k] as string).slice(0,1000)
  }
  if (!out.file_path && typeof src.patch === 'string') { const patch=/^\*\*\* (?:Update|Add|Delete) File:\s*(.+)$/m.exec(src.patch.slice(0,200_000)); if(patch)out.file_path=patch[1].trim().slice(0,1000) }
  // Some providers report path/command with different field names.
  if (!out.file_path && out.path && /^(read|edit|write|apply_patch|replace|view)$/i.test(String(src.tool ?? ''))) out.file_path = out.path
  if (!out.command && out.cmd) out.command = out.cmd
  return out
}
const normalized = (tool: string): string => {
  const name = tool.split('__').pop() ?? tool
  if (/^(read|read_file|view_file)$/i.test(name)) return 'Read'
  if (/^(edit|edit_file|apply_patch|replace|write_file)$/i.test(name)) return 'Edit'
  if (/^(write|create_file)$/i.test(name)) return 'Write'
  if (/^(bash|exec_command|shell|run_command)$/i.test(name)) return 'Bash'
  if (/^(grep|search|grep_search)$/i.test(name)) return 'Grep'
  if (/^glob$/i.test(name)) return 'Glob'
  return name
}
function sameActor(a: Event, b: MapTool): boolean {
  return a.agent === b.agent && a.workspaceId === b.workspaceId && (a.terminalId ?? null) === (b.terminalId ?? null)
}
function toolArgs(e: MapTool): Record<string,unknown> {
  const args = safeArgs(e.input)
  if (isFileTool(normalized(e.tool)) && !args.file_path && typeof args.path === 'string') args.file_path=args.path
  return args
}
function relative(root: string, path: string): string | null {
  const p = path.replaceAll('\\','/'), base = root.replaceAll('\\','/').replace(/\/$/,'')
  if (/^(?:[A-Za-z]:\/|\/)/.test(p) && !p.startsWith(base+'/')) return null
  const rel = p.startsWith(base+'/') ? p.slice(base.length+1) : p.replace(/^\.\//,'')
  if (!rel || rel.startsWith('/') || rel.split('/').includes('..')) return null
  return rel
}
function asObject(value: unknown): Record<string,unknown> { return value && typeof value==='object' && !Array.isArray(value) ? value as Record<string,unknown> : {} }
export class ProjectMapTracker {
  private events: Event[] = []
  private append(event: Event): void { this.events.push(event); if(this.events.length>LIMIT) this.events.splice(0,this.events.length-LIMIT) }
  before(e: MapTool, now=Date.now()): void {
    if (e.callId && this.events.some(x=>sameActor(x,e)&&x.callId===e.callId)) return
    this.append({agent:e.agent,workspaceId:e.workspaceId,terminalId:e.terminalId,tool:normalized(e.tool),callId:e.callId,args:toolArgs(e),at:now})
  }
  after(e: MapTool, now=Date.now()): void {
    const tool=normalized(e.tool), args=toolArgs(e), out=asObject(e.output)
    let event = [...this.events].reverse().find(x=>sameActor(x,e)&&x.tool===tool && (e.callId ? x.callId===e.callId : x.ended===undefined))
    if(event?.ended!==undefined) return
    if(!event) {event={agent:e.agent,workspaceId:e.workspaceId,terminalId:e.terminalId,tool,callId:e.callId,args,at:now};this.append(event)}
    event.ended=now;event.args=args;event.ok=!(out.isError===true||out.success===false||out.failed===true||typeof out.error==='string')
    if(event.ok) event.background=taskStarted(tool,args,out)
    if(event.ok && /^TaskStop$/i.test(tool)) event.stopped=String(args.task_id||args.shell_id||'')
    if(event.ok && /^TaskOutput$/i.test(tool) && typeof out.status==='string' && (args.task_id||args.shell_id)) event.completion={id:String(args.task_id||args.shell_id),status:taskEnd(out.status)}
  }
  snapshot(root: string, workspaceId: string, areas: Area[], agents: PodAgent[]): { stats: Record<string,AreaStat>; agents: MapAgent[]; tasks: MapTask[]; unplanned: boolean } {
    const team: MapAgent[]=agents.map(a=>({id:a.key,name:agentDisplayName(a).slice(0,80),status:a.state==='working'||a.state==='blocked'||a.state==='waiting'?'running':'done',area:null,doing:a.state==='blocked'||a.state==='waiting'?'Needs you':null,tools:0,startedAt:a.since,endedAt:a.state==='done'?a.since:null,loose:true,trail:[]}))
    const stats: Record<string,AreaStat>=Object.create(null), tasks=new Map<string,MapTask>()
    const relevant=this.events.filter(e=>e.workspaceId===workspaceId || (!!e.terminalId && agents.some(a=>a.terminalId===e.terminalId)))
    let unplanned=false
    for(const e of relevant){
      const candidates=agents.filter(a=>e.terminalId ? a.terminalId===e.terminalId : a.agent===e.agent)
      const agent=candidates.length===1?team.find(a=>a.id===candidates[0].key):undefined
      const raw=toolPath(e.tool,e.args), file=raw?relative(root,raw):null
      let area=file!==null?resolveArea(file,areas):null
      if(area===null&&typeof e.args.command==='string') area=commandArea(e.args.command,root,areas)
      if(area===UNPLANNED_AREA) unplanned=true
      const touched=file&&isFileTool(e.tool)?file:null
      if(area&&e.ended!==undefined&&e.ok){
        const prev=stats[area]??{reads:0,edits:0,lastAt:0,lastBy:agent?.id??e.agent};const edited=isEdit(e.tool), name=touched?.split('/').pop()
        stats[area]={...prev,reads:prev.reads+(edited?0:1),edits:prev.edits+(edited?1:0),lastAt:e.ended,lastBy:agent?.id??e.agent,lastFile:name??prev.lastFile,lastFileCalls:name===prev.lastFile?(prev.lastFileCalls??0)+1:1,recent:touched?touchFile(prev.recent??[],touched,edited,e.ended):prev.recent}
      }
      if(agent){
        if(area&&agent.area!==area){if(agent.area)agent.movedAt=e.at;agent.area=area;agent.trail=[...(agent.trail??[]),area].slice(-8)}
        agent.lastTool=e.tool;agent.tools+=e.ended!==undefined?1:0;agent.loose=area===null
        // Only before-events known to be in flight light a file. A terminal may die mid-call.
        if(agent.status==='running'&&agent.doing!=='Needs you'){
          agent.doing=e.ended===undefined?describeCall(e.tool,e.args):null
          agent.file=e.ended===undefined?touched:null
        }
      }
      if(e.background){const id=`${e.terminalId??e.agent}:${e.background.id}`;tasks.set(id,{...e.background,id,area:area===UNPLANNED_AREA?null:area,status:'running',startedAt:e.ended??e.at,endedAt:null})}
      const taskId=e.stopped||e.completion?.id;if(taskId){const task=tasks.get(`${e.terminalId??e.agent}:${taskId}`);if(task){task.status=e.stopped?'stopped':e.completion!.status;task.endedAt=task.status==='running'?null:e.ended??e.at}}
    }
    return {stats,agents:team,tasks:[...tasks.values()].slice(-12),unplanned}
  }
}
