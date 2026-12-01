// Read-only observations of the tool events Orca actually exposes. Requests for a child are
// deliberately distinguished from confirmed child IDs and explicitly reported lifecycle states.
import type { AgentOverview, DelegationState, ObservedCall, ObservedDelegation, PodAgent, ReportedTask } from '../protocol'
import type { MapTask } from '../project-map/types'
import { redact, taskEnd, taskStarted } from '../project-map/core'
import { shortToolName } from '../tools'
import type { MapTool } from '../project-map/tracker'

type RecordValue=Record<string,unknown>
type TaskChange={source:ReportedTask['source'];replace:boolean;tasks:ReportedTask[];removed:string[]}
type Observation={id:string;agent:string;workspaceId:string|null;terminalId?:string;callId?:string;tool:string;detail:string|null;at:number;ended:number|null;failed:boolean;delegation?:ObservedDelegation;childUpdates?:{id:string;state:DelegationState}[];job?:Pick<MapTask,'id'|'kind'|'what'>|null;jobUpdate?:{id:string;state:MapTask['status']};taskChange?:TaskChange}
const LIMIT=600
const object=(value:unknown):RecordValue=>value&&typeof value==='object'&&!Array.isArray(value)?value as RecordValue:{}
const text=(value:unknown,max=100):string|null=>typeof value==='string'&&value.trim()?redact(value.slice(0,2000).replace(/\s+/g,' ').trim()).slice(0,max):null
function outputObject(value:unknown):RecordValue{
  if(typeof value==='string'&&value.length<24_000){try{return object(JSON.parse(value))}catch{return {}}}
  const out=object(value),nested=object(out.result??out.tool_response)
  if(Object.keys(nested).length)return {...out,...nested}
  if(Array.isArray(out.content))for(const part of out.content.slice(0,3)){const body=object(part).text;if(typeof body==='string'&&body.length<24_000){try{const parsed=object(JSON.parse(body));if(Object.keys(parsed).length)return {...out,...parsed}}catch{/* non-JSON text is not a lifecycle report */}}}
  return out
}
function first(v:RecordValue,keys:string[]):string|null{for(const key of keys){const s=text(v[key]);if(s)return s}return null}
const childId=(v:RecordValue)=>first(v,['agentId','agent_id','childAgentId','child_agent_id','thread_id','threadId'])
const spawn=(tool:string)=>/^(agent|task|spawn_agent|spawnagent|delegate_agent|delegate_task)$/i.test(tool)
function stateOf(status:unknown):DelegationState|null{
 if(typeof status!=='string')return null
 if(/^(running|working|in_progress|pending|active)$/i.test(status))return 'reported-running'
 if(/^(completed|complete|done|success|succeeded|finished)$/i.test(status))return 'reported-complete'
 if(/^(failed|error|timeout|timed_out)$/i.test(status))return 'failed'
 if(/^(closed|cancelled|canceled|stopped|shutdown|killed)$/i.test(status))return 'stopped'
 return null
}
function detailOf(input:unknown):string|null{
 const args=object(input)
 for(const k of ['file_path','notebook_path','path'])if(typeof args[k]==='string')return text((args[k] as string).split(/[\\/]/).pop(),100)
 return first(args,['command','cmd','description','pattern','query','name','subagent_type','agent_type'])
}
function labelOf(input:unknown):string{return first(object(input),['description','name','nickname','subagent_type','agent_type','role'])??'Delegated task'}
function sameActor(a:Observation,b:MapTool):boolean{return a.agent===b.agent&&a.workspaceId===b.workspaceId&&(a.terminalId??null)===(b.terminalId??null)}
function taskState(value:unknown):ReportedTask['state']|null {
 if(typeof value!=='string')return null
 if(/^(pending|todo|not_started|open)$/i.test(value))return 'todo'
 if(/^(in_progress|working|running|active)$/i.test(value))return 'working'
 if(/^(blocked|waiting|stuck)$/i.test(value))return 'blocked'
 if(/^(complete|completed|done|finished)$/i.test(value))return 'done'
 return null
}
const identifier=(value:unknown):string|null=>typeof value==='number'&&Number.isFinite(value)?String(value):text(value,100)
function taskChange(tool:string,args:RecordValue,out:RecordValue,at:number):TaskChange|undefined {
 const name=tool.toLowerCase(), source:ReportedTask['source']=name==='todowrite'||name==='update_plan'?'agent-plan':'task-tool'
 const fromList=(values:unknown[]):ReportedTask[]=>values.slice(0,100).flatMap((value,i)=>{const task=object(value),title=first(task,['content','step','subject','title','description']),state=taskState(task.status);if(!title||!state)return [];const id=identifier(task.id??task.taskId??task.task_id)??`${source}:${i}`;return [{id,title,state,source,updated:at}]})
 if(name==='todowrite'&&Array.isArray(args.todos))return{source,replace:true,tasks:fromList(args.todos),removed:[]}
 if(name==='update_plan'&&Array.isArray(args.plan))return{source,replace:true,tasks:fromList(args.plan),removed:[]}
 if(name==='tasklist'&&Array.isArray(out.tasks))return{source,replace:true,tasks:fromList(out.tasks),removed:[]}
 if(name==='taskcreate'||name==='taskupdate'){
  const result=object(out.task),id=identifier(out.taskId??out.task_id??result.id??out.id??args.taskId??args.task_id)
  if(!id)return undefined
  if(args.status==='deleted'||out.status==='deleted')return{source,replace:false,tasks:[],removed:[id]}
  const state=taskState(result.status??out.status??args.status)??(name==='taskcreate'?'todo':null)
  if(!state)return undefined
  const title=first(result,['subject','title','content'])??first(args,['subject','title','content'])??`Task ${id}`
  return{source,replace:false,tasks:[{id,title,state,source,updated:at}],removed:[]}
 }
 return undefined
}
const eventName=(tool:string)=>shortToolName(tool).replace(/^functions[./]/,'')
const jobTool=(tool:string)=>/^(bash|exec_command|shell|run_command)$/i.test(tool)?'Bash':({monitor:'Monitor',workflow:'Workflow',powershell:'PowerShell'} as Record<string,string>)[tool.toLowerCase()]??tool

export class OverviewTracker {
 private events:Observation[]=[]
 private sequence=0
 private make(e:MapTool,at:number):Observation{
  const tool=eventName(e.tool),id=`call-${++this.sequence}`
  const event:Observation={id,agent:e.agent,workspaceId:e.workspaceId,terminalId:e.terminalId,callId:e.callId,tool,detail:detailOf(e.input),at,ended:null,failed:false}
  if(spawn(tool))event.delegation={id,label:labelOf(e.input),childId:null,state:'requested',at,updated:at}
  this.events.push(event);if(this.events.length>LIMIT)this.events.splice(0,this.events.length-LIMIT);return event
 }
 before(e:MapTool,at=Date.now()):void{
  if(e.callId&&this.events.some(o=>sameActor(o,e)&&o.callId===e.callId))return
  this.make(e,at)
 }
 after(e:MapTool,at=Date.now()):void{
  const tool=eventName(e.tool),args=object(e.input),out=outputObject(e.output)
  let item=[...this.events].reverse().find(o=>sameActor(o,e)&&o.tool===tool&&(e.callId?o.callId===e.callId:o.ended===null))
  if(item&&item.ended!==null)return
  item=item??this.make(e,at);item.ended=at;item.detail=detailOf(e.input)??item.detail
  item.failed=out.isError===true||out.success===false||out.failed===true||typeof out.error==='string'||!!(out.error&&typeof out.error==='object')
  if(item.delegation){const id=childId(out),reported=stateOf(out.status);item.delegation={...item.delegation,childId:id,label:first(out,['nickname','agent_name','name'])??item.delegation.label,updated:at,state:item.failed?'failed':reported??(id?'reported-started':'returned')}}
  if(!item.failed){
   // Match later lifecycle reports only by an explicit child ID; never infer children from names.
   const updates:{id:string;state:DelegationState}[]=[]
   if(/^(wait_agent|close_agent|send_input|resume_agent)$/i.test(tool)){
    const status=stateOf(out.status),id=childId(out)??childId(args)??first(args,['id'])
    if(status&&id)updates.push({id,state:status})
    for(const [key,value] of Object.entries(object(out.status))){const explicit=stateOf(value)??stateOf(object(value).status);if(explicit&&key.length<=100)updates.push({id:key,state:explicit})}
   }
   if(updates.length)item.childUpdates=updates.slice(0,30)
   const safeArgs:RecordValue={command:first(args,['command','cmd'])??'',description:first(args,['description'])??'',name:first(args,['name'])??''}
   item.job=taskStarted(jobTool(tool),safeArgs,out)
   // Codex's terminal tool reports a session ID while a command remains in progress, and an
   // explicit exit code when write_stdin observes its end. No command is run by this plugin.
   const shellSession=identifier(out.session_id??out.sessionId),exit=out.exit_code??out.exitCode
   if(!item.job&&tool.toLowerCase()==='exec_command'&&shellSession&&typeof exit!=='number')item.job={id:`shell:${shellSession}`,kind:'shell',what:first(args,['cmd','command'])??'Shell command'}
   const inputSession=identifier(args.session_id??args.sessionId)
   if(tool.toLowerCase()==='write_stdin'&&inputSession&&typeof exit==='number')item.jobUpdate={id:`shell:${inputSession}`,state:exit===0?'done':'failed'}
   item.taskChange=taskChange(tool,args,out,at)
   const jobId=first(args,['task_id','shell_id','taskId'])
   if(jobId&&/^taskstop$/i.test(tool))item.jobUpdate={id:jobId,state:'stopped'}
   if(jobId&&/^taskoutput$/i.test(tool)&&typeof out.status==='string')item.jobUpdate={id:jobId,state:taskEnd(out.status)}
  }
 }
 snapshot(agents:PodAgent[]):AgentOverview[]{
  const grouped=new Map<string,Observation[]>()
  for(const item of this.events){
   const candidates=agents.filter(a=>item.terminalId?a.terminalId===item.terminalId:item.workspaceId===a.workspaceId&&item.agent===a.agent)
   // Null terminal IDs must match one, and only one, provider in the same workspace.
   if(candidates.length!==1)continue
   const key=candidates[0].key,list=grouped.get(key)??[];list.push(item);grouped.set(key,list)
  }
  return agents.map(a=>{
   const items=grouped.get(a.key)??[],children=new Map<string,ObservedDelegation>(),jobs=new Map<string,MapTask>(),tasks=new Map<string,ReportedTask>()
   for(const item of items){
    if(item.delegation){const child=item.delegation,key=child.childId??child.id;children.set(key,{...child})}
    for(const update of item.childUpdates??[]){const child=children.get(update.id);if(child)children.set(update.id,{...child,state:update.state,updated:item.ended??item.at})}
    if(item.job)jobs.set(item.job.id,{...item.job,area:null,status:'running',startedAt:item.ended??item.at,endedAt:null})
    if(item.jobUpdate){const job=jobs.get(item.jobUpdate.id);if(job)jobs.set(job.id,{...job,status:item.jobUpdate.state,endedAt:item.jobUpdate.state==='running'?null:item.ended??item.at})}
    const change=item.taskChange
    if(change){if(change.replace)for(const [key,old] of tasks)if(old.source===change.source)tasks.delete(key);for(const id of change.removed)tasks.delete(`${change.source}:${id}`);for(const task of change.tasks){const key=`${task.source}:${task.id}`,old=tasks.get(key);tasks.set(key,old&&task.title===`Task ${task.id}`?{...task,title:old.title}:task)}}
   }
   const calls:ObservedCall[]=items.slice(-12).reverse().map(item=>({id:item.id,tool:item.tool,detail:item.detail,at:item.at,ended:item.ended,state:item.failed?'failed':item.ended===null?'in-flight':'returned'}))
   return {key:a.key,observed:items.length,calls,delegations:[...children.values()].sort((x,y)=>y.updated-x.updated).slice(0,10),jobs:[...jobs.values()].reverse().slice(0,10),tasks:[...tasks.values()].sort((x,y)=>{const order={blocked:0,working:1,todo:2,done:3};return order[x.state]-order[y.state]||y.updated-x.updated}).slice(0,100)}
  })
 }
}
