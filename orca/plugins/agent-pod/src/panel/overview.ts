import { agentDisplayName, providerLabel, type AgentOverview, type ExecutionMetrics, type DelegationState, type ObservedCall, type OverviewSnapshot, type PodAgent, type PodWorkspace, type WorkspaceOverview } from '../protocol'
import { stationArt } from './operations-art'
import { ago } from './pod'
import { needs, workspaceName } from './navigator'

type Model={agents:PodAgent[];workspaces:PodWorkspace[];demo:boolean;loading:boolean;problem:string|null;filterActive:boolean;showToolDetail:boolean}
const make=<K extends keyof HTMLElementTagNameMap>(tag:K,cls='',text?:string):HTMLElementTagNameMap[K]=>{const node=document.createElement(tag);node.className=cls;if(text!==undefined)node.textContent=text;return node}
const word=(a:PodAgent)=>needs(a)?'Needs you':a.state==='working'?'Working':'Done'
const color=(a:PodAgent)=>needs(a)?'needs':a.state
const badge=(text:string,cls='')=>make('span',`state-pill ${cls}`,text)
const delegationLabels:Record<DelegationState,[string,string]>={requested:['Requested','working'],'reported-running':['Reported running','working'],'reported-started':['Started · status unknown',''], 'reported-complete':['Reported complete','done'],returned:['Returned',''],failed:['Failed','needs'],stopped:['Stopped','']}
const jobLabels={running:'Reported running',done:'Reported done',failed:'Failed',stopped:'Stopped'}
function action(text:string,callback:()=>void,key:string,cls='text-button'):HTMLButtonElement{const node=make('button',cls,text);node.type='button';node.dataset.focusKey=key;node.addEventListener('click',callback);return node}
function titleRow(title:string, count?:number):HTMLElement{const header=make('div','detail-heading');header.append(make('span','',title));if(count!==undefined)header.append(make('span','detail-count',String(count)));return header}
function emptyText(text:string):HTMLElement{return make('div','detail-empty',text)}
function renderJobRow(label:string,meta:string,status:string,statusClass=''):HTMLElement{const row=make('div','detail-row');const labelWrap=make('div','detail-label');const title=make('div','detail-title',label);title.title=label;labelWrap.append(title);if(meta)labelWrap.append(make('div','detail-meta',meta));row.append(labelWrap,badge(status,statusClass));return row}
const displayCall=(c:ObservedCall,show:boolean)=>c.tool+(show&&c.detail?` · ${c.detail}`:'')
function demoDetails(a:PodAgent):AgentOverview{
 const now=Date.now(),i=Number(a.key.split('-').at(-1))||0
 const calls:ObservedCall[]=a.tools.slice(-6).reverse().map((c,index)=>({id:`${a.key}:demo-call:${index}`,tool:c.tool,detail:c.detail,at:c.at,ended:c.at,state:'returned'}))
 if(a.state==='working')calls.unshift({id:`${a.key}:demo-active`,tool:'Read',detail:i%2?'login.test.ts':'session.ts',at:now-5000,ended:null,state:'in-flight'})
 return {key:a.key,observed:calls.length,calls,delegations:i===0?[{id:'demo-child-1',label:'Investigate session refresh',childId:'demo-research',state:'reported-running',at:now-70000,updated:now-10000},{id:'demo-child-2',label:'Review authentication changes',childId:'demo-review',state:'reported-complete',at:now-130000,updated:now-60000}]:i===1?[{id:'demo-request',label:'Review login edge cases',childId:null,state:'requested',at:now-20000,updated:now-20000}]:[],jobs:i===0||i===2?[{id:'demo-job',kind:'shell',what:i===0?'pnpm test auth':'go test ./ingest/...',area:null,status:'running',startedAt:now-45000,endedAt:null}]:[],tasks:i===0?[{id:'demo-task-1',title:'Investigate token expiry',state:'done',source:'agent-plan',updated:now-60000},{id:'demo-task-2',title:'Update refresh flow',state:'working',source:'agent-plan',updated:now-30000},{id:'demo-task-3',title:'Run authentication tests',state:'todo',source:'agent-plan',updated:now-30000}]:i===1?[{id:'demo-task-4',title:'Cover login regression',state:'working',source:'task-tool',updated:now-15000}]:[]}
}
function demoPlan(id:string):WorkspaceOverview{return {workspaceId:id,status:'ready',done:1,total:6,working:2,blocked:1,preview:[{component:'Tests',title:'Integration fixture',state:'stuck'},{component:'Core',title:'Refresh session',state:'working'},{component:'Interface',title:'Improve navigation',state:'working'}]}}

/** Hierarchical overview: real parent agents, observed delegate calls and jobs, and read-only
 * workspace plan summaries. We never infer a child from a tool name alone. */
export class OverviewView {
 private root=document.getElementById('overview')!
 private data:Model|null=null
 private info:OverviewSnapshot|null=null
 private active=false
 private busy=false
 private generation=0
 private timer:ReturnType<typeof setInterval>|null=null
 private expanded=new Map<string,boolean>()
 private planExpanded=new Set<string>()
 private selectedKey:string|null=null
 private signature=''
 private requested=''
 private detailProblem:string|null=null
 constructor(private navigate:(key:string)=>void,private openMap:(id:string)=>void,private clearFilters:()=>void){}
 show():void{if(this.active)return;this.active=true;this.root.hidden=false;this.render(true);void this.refresh();this.timer=setInterval(()=>{if(!document.hidden)void this.refresh()},3500)}
 hide():void{this.active=false;this.root.hidden=true;this.generation++;this.busy=false;if(this.timer)clearInterval(this.timer);this.timer=null}
 reset():void{this.generation++;this.info=null;this.selectedKey=null;this.expanded.clear();this.planExpanded.clear();this.detailProblem=null;this.requested='';this.busy=false;this.signature='';this.data=null;this.root.replaceChildren()}
 update(data:Model):void{this.data=data;if(!this.active)return;this.render();const ids=[...new Set(data.agents.map(a=>a.workspaceId))].slice(0,16).join('|');if(ids!==this.requested&&!data.demo)void this.refresh()}
 private async refresh():Promise<void>{
  if(!this.active||this.busy||!this.data||this.data.demo)return
  const generation=this.generation,workspaceIds=[...new Set(this.data.agents.map(a=>a.workspaceId))].slice(0,16);this.requested=workspaceIds.join('|');this.busy=true
  try{const snapshot=await orca.plugin.request('pod.overview.read',{workspaceIds},{timeoutMs:20000});if(generation!==this.generation)return;this.info=snapshot;this.detailProblem=null;this.render()}
  catch(error){if(generation===this.generation){this.detailProblem=`Detail feed unavailable: ${(error as Error).message}`;this.render()}}
  finally{if(generation===this.generation)this.busy=false}
 }
 private plan(w:PodWorkspace,p:WorkspaceOverview|undefined):HTMLElement{
  const card=make('section','overview-plan');const head=make('div','overview-plan-top');head.append(make('span','', 'Workspace plan'),action('Project Map ›',()=>this.openMap(w.id),`map:${w.id}`,'text-button quiet-action'));card.append(head)
  if(!p){card.append(emptyText(this.info?'Plan summary not loaded. Select this workspace to inspect it.':'Reading plan summary…'));return card}
  if(p.status!=='ready'){card.append(emptyText(p.status==='missing'?'No PLAN.md yet.':p.status==='invalid'?'PLAN.md needs a format check.':'Plan not available on this host.'));return card}
  const percent=p.total?Math.round(100*p.done/p.total):0;const progress=make('div','overview-plan-progress');const track=make('div','overview-track'),fill=make('span');fill.style.width=`${percent}%`;track.append(fill);track.setAttribute('role','progressbar');track.setAttribute('aria-label','Workspace plan completion');track.setAttribute('aria-valuenow',String(percent));track.setAttribute('aria-valuemin','0');track.setAttribute('aria-valuemax','100');progress.append(make('span','plan-completion',`${p.done}/${p.total} tasks`),track,make('strong','',`${percent}%`));card.append(progress)
  const metrics=make('div','plan-preview-counts');metrics.append(make('span','working',`${p.working} in progress`),make('span','needs',`${p.blocked} blocked`),make('span','sub',`${Math.max(0,p.total-p.done-p.working-p.blocked)} to do`));card.append(metrics)
  if(p.preview.length){const expanded=this.planExpanded.has(w.id),toggle=action(expanded?'Hide plan tasks':'Show plan tasks',()=>{if(expanded)this.planExpanded.delete(w.id);else this.planExpanded.add(w.id);this.render(true)},`plan-tasks:${w.id}`,'text-button quiet-action plan-toggle');toggle.setAttribute('aria-expanded',String(expanded));card.append(toggle)}
  if(p.preview.length&&(this.planExpanded.has(w.id))){const tasks=make('div','plan-preview');const label=make('span','eyebrow','Plan tasks · workspace-wide');tasks.append(label);for(const task of p.preview.slice(0,3)){const row=make('div','plan-task');const status=task.state==='stuck'?'Blocked':task.state==='working'?'In progress':'To do';const taskText=make('div','plan-task-text');taskText.append(make('div','detail-title',task.title),make('div','detail-meta',task.component));row.append(make('span',`dot ${task.state==='stuck'?'needs':task.state==='working'?'working':'todo'}`),taskText,badge(status,task.state==='stuck'?'needs':task.state==='working'?'working':''));tasks.append(row)}card.append(tasks)}
  return card
 }
 private agent(a:PodAgent,details:AgentOverview|undefined,index:number,total:number,show:boolean):HTMLElement{
  if(!this.expanded.has(a.key))this.expanded.set(a.key,total===1||needs(a)||index===0||!!details?.delegations.some(d=>d.childId))
  const expanded=this.expanded.get(a.key)===true,card=make('article',`overview-agent ${needs(a)?'attention-card':''}`),header=make('div','overview-agent-head')
  const identity=make('div','agent-identity'),avatar=make('span',`agent-avatar ${color(a)}`,a.agent==='claude'?'Cl':a.agent==='codex'?'Cx':providerLabel(a.agent).slice(0,2));avatar.setAttribute('aria-hidden','true');const names=make('div','agent-identity-text');const name=make('div','agent-card-name',agentDisplayName(a));name.title=agentDisplayName(a);names.append(name,make('div','sub',`${providerLabel(a.agent)} · ${ago(a.since,Date.now())}`));identity.append(avatar,names);header.append(identity,badge(word(a),color(a)));card.append(header)
  const current=details?.calls.find(c=>c.state==='in-flight'),last=details?.calls[0]??(a.tools.length?{tool:a.tools.at(-1)!.tool,detail:a.tools.at(-1)!.detail,state:'returned' as const,id:'fallback',at:a.tools.at(-1)!.at,ended:a.tools.at(-1)!.at}:undefined)
  const call=make('div','current-work');call.append(make('span','eyebrow',a.task?'Assigned task':'Current work'))
  if(a.task)call.append(make('div','current-task',a.task))
  const text=needs(a)?'Waiting for your input':a.state==='done'?'Agent finished':current?displayCall(current,show):last?`Last tool · ${displayCall(last,show)}`:'Working · no tool report yet'
  const work=make('div',`current-line ${needs(a)?'needs':current&&a.state==='working'?'working':''}`);work.append(make('span',`dot ${color(a)}`),make('span','current-text',text));call.append(work);card.append(call)
  const delegates=details?.delegations??[],jobs=details?.jobs??[],tasks=details?.tasks??[],toolCount=Math.max(details?.observed??0,a.tools.length),confirmed=delegates.filter(d=>d.childId).length,reported=toolCount>0||delegates.length>0||jobs.length>0||tasks.length>0
  const metrics=make('div','agent-metrics');for(const [value,label] of [[reported?confirmed:'—','Subagents'],[reported?tasks.length:'—','Tasks'],[reported?jobs.length:'—','Jobs'],[toolCount,'Tools']] as const){const metric=make('div','agent-metric');metric.append(make('strong','',String(value)),make('span','',label));metrics.append(metric)}card.append(metrics)
  const actions=make('div','agent-actions');const expand=action(expanded?'Hide details':'Show details',()=>{this.expanded.set(a.key,!expanded);this.render(true)},`expand:${a.key}`,'text-button quiet-action');expand.setAttribute('aria-expanded',String(expanded));actions.append(expand,action(a.terminalId?'Open agent ↗':'Open workspace ↗',()=>this.navigate(a.key),`open:${a.key}`,'text-button open-agent'));card.append(actions)
  if(expanded){
   const body=make('div','agent-detail-body');const children=make('section','detail-section');children.append(titleRow('Subagents & delegation',delegates.length))
   if(!delegates.length)children.append(emptyText('No subagent or delegation reports yet.'))
   for(const d of delegates){const [label,cls]=delegationLabels[d.state];children.append(renderJobRow(d.label,d.childId?`Reported child · ${d.childId.slice(0,32)}${d.childId.length>32?'…':''}`:'Delegation call · child ID not reported',label,cls))}
   body.append(children)
   const taskSection=make('section','detail-section');taskSection.append(titleRow('Agent tasks',tasks.length));if(!tasks.length)taskSection.append(emptyText('No agent task list reported.'))
   for(const task of tasks.slice(0,8)){const label={todo:'To do',working:'In progress',blocked:'Blocked',done:'Done'}[task.state];taskSection.append(renderJobRow(task.title,task.source==='agent-plan'?'Reported agent plan':'Reported task tool',label,task.state==='working'?'working':task.state==='blocked'?'needs':task.state==='done'?'done':''))}
   if(tasks.length>8)taskSection.append(emptyText(`${tasks.length-8} more reported tasks.`));body.append(taskSection)
   const background=make('section','detail-section');background.append(titleRow('Background tasks',jobs.length));if(!jobs.length)background.append(emptyText('No background tasks reported.'))
   for(const j of jobs)background.append(renderJobRow(show?j.what:j.kind,`${j.kind}${j.startedAt!==null?` · ${ago(j.startedAt,j.endedAt??Date.now())}`:''}`,jobLabels[j.status],j.status==='running'?'working':j.status==='done'?'done':j.status==='failed'?'needs':''))
   body.append(background)
   const history=make('section','detail-section');history.append(titleRow('Recent tool calls',Math.min(5,details?.calls.length??a.tools.length)));const calls=details?.calls.length?details.calls.slice(0,5):a.tools.slice(-5).reverse().map((c,i):ObservedCall=>({id:`fallback-${i}`,tool:c.tool,detail:c.detail,at:c.at,ended:c.at,state:'returned'}))
   if(!calls.length)history.append(emptyText('No tool events exposed for this agent yet.'))
   for(const c of calls)history.append(renderJobRow(displayCall(c,show),ago(c.ended??c.at,Date.now())+' ago',c.state==='failed'?'Failed':c.state==='in-flight'?(a.state==='working'?'In flight':'Started · no result'):'Returned',c.state==='failed'?'needs':c.state==='in-flight'?'working':''))
   body.append(history);card.append(body)
  }
  return card
 }
 private execution(metrics:ExecutionMetrics[]):HTMLElement{
  const section=make('details','execution-summary');const head=make('summary','execution-title')
  head.append(make('strong','','Execution activity'),make('span','sub',metrics.length?`${metrics.length} reporting ${metrics.length===1?'provider':'providers'} · host-wide`:'No lifecycle events yet'))
  section.append(head)
  const body=make('div','execution-body')
  if(!metrics.length)body.append(emptyText('Workbench lifecycle adapters report here after providers start with hooks enabled.'))
  for(const m of metrics){
   const row=make('div','execution-row')
   const label=make('div','execution-provider');label.append(make('strong','',providerLabel(m.provider)),make('span','sub',`${m.last?m.last.replaceAll('_',' '):'Last event'} · ${ago(m.at,Date.now())} ago`))
   row.append(label)
   for(const [name,key] of [['Starts','session_start'],['Turns ended','turn_end'],['Tools finished','tool_after'],['Children started','child_start']] as const){
    const metric=make('div','execution-metric');metric.append(make('strong','',String(m.counts[key]??'—')),make('span','sub',name));row.append(metric)
   }
   body.append(row)
  }
  body.append(make('div','detail-empty','Cumulative hook events, not unique sessions, task totals, token usage or cost. Native approvals and event coverage vary by provider.'))
  section.append(body);return section
 }
 private render(force=false):void{
  if(!this.active||!this.data)return
  const data=this.data,visible=data.agents,info:OverviewSnapshot|null=data.demo?{agents:visible.map(demoDetails),workspaces:data.workspaces.filter(w=>visible.some(a=>a.workspaceId===w.id)).map(w=>demoPlan(w.id)),at:Date.now()}:this.info
  if(!visible.some(a=>a.key===this.selectedKey))this.selectedKey=null
  const signature=JSON.stringify([this.selectedKey,data.agents,data.workspaces,data.demo,data.loading,data.problem,data.filterActive,data.showToolDetail,data.demo?visible.map(a=>[a.key,a.state,a.tools.at(-1)?.at]):info?.agents,info?.workspaces,info?.execution,this.detailProblem,Array.from(this.expanded),Array.from(this.planExpanded),Math.floor(Date.now()/10000)])
  if(!force&&signature===this.signature)return;this.signature=signature
  const executionOpen=this.root.querySelector<HTMLDetailsElement>('.execution-summary')?.open??false;const focus=(document.activeElement as HTMLElement|null)?.dataset.focusKey,inspectorScroll=this.root.querySelector('.ops-inspector')?.scrollTop??0
  const frag=document.createDocumentFragment(),lead=make('div','section-lead overview-lead');const heading=make('div','ops-heading');heading.append(make('div','section-title','Operations floor'),make('div','sub',data.demo?'Simulation · select any station':'Live workspaces · select any station'));lead.append(heading);frag.append(lead)
  if(visible.length){const legend=make('div','ops-legend');for(const [label,state] of [['Working','working'],['Needs you','needs'],['Done','done']]){const item=make('span');item.append(make('i',`dot ${state}`),document.createTextNode(label));legend.append(item)}legend.append(make('span','legend-explain','⑂ Subagents   ▤ Tasks   ▥ Jobs'));lead.append(legend)}
  if(!data.demo){const execution=this.execution(info?.execution??[]);(execution as HTMLDetailsElement).open=executionOpen;frag.append(execution)}
  if(!visible.length){const box=make('div','empty');box.append(make('strong','',data.problem?'Connection issue':data.loading?'Connecting…':data.filterActive?'No matching agents':'No agents yet'),make('div','',data.problem??(data.loading?'Reading your Orca workspaces.':data.filterActive?'Clear the filters to see other agents.':'Start an agent in Orca, or try demo mode.')));if(data.filterActive)box.append(action('Clear filters',this.clearFilters,'empty-clear'));frag.append(box)}
  if(this.detailProblem&&!data.demo)frag.append(make('div','overview-warning',this.detailProblem))
  const layout=make('div',`ops-layout ${this.selectedKey?'has-inspector':''}`),rooms=make('div','ops-rooms');layout.append(rooms)
  const groups=new Map<string,PodAgent[]>();for(const a of visible){const members=groups.get(a.workspaceId)??[];members.push(a);groups.set(a.workspaceId,members)}
  for(const [id,agents] of groups){
   const workspace=data.workspaces.find(w=>w.id===id);if(!workspace)continue
   const room=make('section',`ops-room ${agents.length>2?'wide-bay':''}`),head=make('div','ops-room-head'),identity=make('div','workspace-identity')
   const name=make('h3','workspace-title',workspace.name);name.title=workspace.name
   const meta=make('div','bay-meta');meta.append(make('span','',workspace.project&&workspace.project!==workspace.name?workspace.project:'Workspace'),make('span','',`${agents.length} ${agents.length===1?'agent':'agents'}`))
   const indicators=make('div','bay-status');for(const [state,label] of [['working','working'],['needs','need input'],['done','done']]){const n=agents.filter(a=>color(a)===state).length;if(n){const el=make('span',`bay-indicator ${state}`);el.append(make('i',`dot ${state}`),document.createTextNode(String(n)));el.title=`${n} ${label}`;indicators.append(el)}}
   identity.append(meta,name,indicators)
   head.append(identity,this.plan(workspace,info?.workspaces.find(w=>w.workspaceId===id)));room.append(head)
   const floor=make('div',`ops-floor ${agents.length===1?'solo-bay':''}`),grid=make('div','ops-stations')
   for(const a of agents){
    const d=info?.agents.find(x=>x.key===a.key),button=action('',()=>{this.selectedKey=this.selectedKey===a.key?null:a.key;if(this.selectedKey)this.expanded.set(a.key,true);this.render(true)},`station:${a.key}`,'ops-station')
    button.dataset.state=color(a);button.setAttribute('aria-pressed',String(this.selectedKey===a.key));button.setAttribute('aria-label',`Inspect ${agentDisplayName(a)} · ${word(a)}`)
    const art=new DOMParser().parseFromString(stationArt(a,d,data.showToolDetail),'image/svg+xml').documentElement
    button.append(document.importNode(art,true))
    const label=make('div','station-label'),name=make('strong','',agentDisplayName(a));name.title=a.task?agentDisplayName(a)+' · '+a.task:agentDisplayName(a);const status=make('span',`station-state ${color(a)}`);status.append(make('i',`dot ${color(a)}`),document.createTextNode(word(a)));label.append(name,status);button.append(label)
    const confirmed=d?.delegations.filter(x=>x.childId).length??0,requests=(d?.delegations.length??0)-confirmed,reported=!!(d&&(d.observed||d.delegations.length||d.tasks.length||d.jobs.length))
    const counts=make('div','station-counts')
    counts.append(make('span','station-provider',providerLabel(a.agent)))
    for(const [label,value,icon] of [['Subagents',reported?String(confirmed)+(requests?'+'+requests+'?':''):'—','⑂'],['Tasks',reported?String(d!.tasks.length):'—','▤'],['Jobs',reported?String(d!.jobs.length):'—','▥']]){const metric=make('span','station-counter');metric.title=label+(label==='Subagents'&&requests?' · ? = unconfirmed delegation':'');metric.append(make('span','counter-icon',icon),make('span','',value));counts.append(metric)}
    button.append(counts);grid.append(button)
   }
   floor.append(grid);room.append(floor);rooms.append(room)
  }
  const selected=visible.find(a=>a.key===this.selectedKey)
  if(selected){
   const inspector=make('aside','ops-inspector'),head=make('div','inspector-head')
   head.append(make('strong','','Station inspector'),action('Close ×',()=>{this.selectedKey=null;this.render(true);this.root.querySelector<HTMLButtonElement>('[data-focus-key="'+CSS.escape('station:'+selected.key)+'"]')?.focus({preventScroll:true})},'close-inspector','text-button quiet-action'))
   inspector.append(head,this.agent(selected,info?.agents.find(d=>d.key===selected.key),0,1,data.showToolDetail));layout.append(inspector)
  }
  frag.append(layout)
  if(visible.length)frag.append(make('div','overview-disclaimer',data.demo?'Demo activity is simulated.':'Subagent and task details appear only when Orca reports them. Plan tasks are workspace-wide.'))
  this.root.replaceChildren(frag);const inspector=this.root.querySelector('.ops-inspector');if(inspector)inspector.scrollTop=inspectorScroll;if(focus)Array.from(this.root.querySelectorAll<HTMLButtonElement>('[data-focus-key]')).find(b=>b.dataset.focusKey===focus)?.focus({preventScroll:true})
 }
}
