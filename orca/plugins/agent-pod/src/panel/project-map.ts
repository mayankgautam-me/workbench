import type { MapWorkspace, PodAgent, ProjectMapSnapshot } from '../protocol'
import { parsePlan, UNPLANNED_AREA } from '../project-map/core'
import { drawMap, TASK_GROUPS } from '../project-map/draw'
import type { AreaStat, MapAgent, PlanTask } from '../project-map/types'
import { agentName, workspaceName } from './navigator'

const PLAN_EXAMPLE = `# My project

## Core {#core}
tech: TypeScript
files: [src/core/**]
- [x] Foundation {#core-setup}
- [~] Refresh session {#core-refresh}

## Interface {#ui}
tech: HTML, Canvas
files: [src/ui/**]
needs: [core]
- [~] Improve navigation {#ui-navigation}
- [ ] Add shortcuts {#ui-keys}

## Tests {#tests}
tech: Tests
files: [tests/**]
needs: [core, ui]
- [!] Integration fixture {#test-integration}
- [ ] End-to-end verification {#test-e2e}`
const el = <T extends HTMLElement>(id:string)=>document.getElementById(id) as T

/** Port of the original Claude SVG renderer, driven by an Orca workspace selector. */
export class ProjectMapView {
  private root=el('project-map')
  private picker=el<HTMLSelectElement>('map-workspace')
  private canvas=el('map-drawing')
  private status=el('map-status')
  private progress=el('map-progress')
  private message=el('map-message')
  private taskControls=el('map-task-controls')
  private percent=el('map-percent')
  private track=el('map-progress-track')
  private progressFill=el('map-progress-fill')
  private checks=el<HTMLDetailsElement>('map-problems')
  private checksList=el('map-problem-list')
  private foldButtons=el('map-folds')
  private card=el<HTMLSelectElement>('map-card')
  private state=el('map-check-status')
  private plan:ProjectMapSnapshot|null=null
  private workspaces:MapWorkspace[]=[]
  private timer:ReturnType<typeof setInterval>|null=null
  private active=false
  private demo=false
  private loading=false
  private generation=0
  private folded=new Set<PlanTask['state']>()
  private openedCard=''
  private signature=''
  private foldSignature=''
  private lastWidth=0
  private resizePending=false
  private lastWorkspaces=0
  private preferred=''
  private selected=''
  private showToolDetail=true
  private readonly motion=matchMedia('(prefers-reduced-motion: reduce)')
  constructor(private data:()=>{workspaces:MapWorkspace[];agents:PodAgent[];showToolDetail:boolean}) {
    this.picker.addEventListener('change',()=>{this.selected=this.picker.value;this.plan=null;this.generation++;this.loading=false;this.render(true);void this.refresh()})
    el('map-refresh').addEventListener('click',()=>{this.lastWorkspaces=0;void this.refresh()})
    this.checks.addEventListener('toggle',()=>{if(this.checks.open)void this.refresh()})
    this.card.addEventListener('change',()=>{this.openedCard=this.card.value;this.render(true)})
    // Watch the viewport, not the SVG's own height. Schedule outside the observer's delivery
    // phase, otherwise replacing a drawing can create a ResizeObserver feedback loop.
    new ResizeObserver(()=>{
      if(!this.active||this.resizePending)return
      const width=Math.max(280,this.canvas.clientWidth||this.root.clientWidth)
      if(Math.abs(width-this.lastWidth)<1)return
      this.resizePending=true
      requestAnimationFrame(()=>{this.resizePending=false;if(this.active)this.render()})
    }).observe(this.root)
    el('map-example').textContent=PLAN_EXAMPLE
  }
  selectWorkspace(id:string):void {this.selected=id;this.plan=null;this.generation++;this.loading=false;this.lastWorkspaces=0;if(this.active){this.render(true);void this.refresh()}}
  setFocused(id:string):void { this.preferred=id; if(this.active&&!this.selected)void this.refresh() }
  setDemo(demo:boolean):void {
    if(demo===this.demo)return
    this.demo=demo;this.selected='';this.plan=null;this.lastWorkspaces=0;this.generation++;this.loading=false
    if(this.active){this.render(true);void this.refresh()}
  }
  show():void {
    if(this.active)return;this.active=true;this.root.hidden=false;this.lastWorkspaces=0;this.render(true);void this.refresh()
    this.timer=setInterval(()=>{if(!document.hidden)void this.refresh()},2500)
  }
  hide():void { this.active=false;this.root.hidden=true;this.generation++;this.loading=false;if(this.timer)clearInterval(this.timer);this.timer=null }
  private setWorkspaces(workspaces:MapWorkspace[]):void {
    const options=JSON.stringify(workspaces), old=JSON.stringify(this.workspaces)
    this.workspaces=workspaces
    if(!workspaces.some(w=>w.id===this.selected))this.selected=workspaces.find(w=>w.id===this.preferred)?.id??workspaces[0]?.id??''
    if(options!==old){this.picker.replaceChildren();for(const w of [...workspaces].sort((a,b)=>workspaceName(a).localeCompare(workspaceName(b))))this.picker.add(new Option(workspaceName(w)+(w.local?'':' · remote'),w.id))}
    this.picker.value=this.selected;this.picker.disabled=!workspaces.length
  }
  async refresh():Promise<void> {
    if(!this.active||this.loading)return
    const generation=this.generation;this.loading=true
    try{
      const {workspaces, agents, showToolDetail}=this.data();this.showToolDetail=showToolDetail
      if(this.demo){
        this.setWorkspaces(workspaces)
        this.plan=this.demoPlan(this.selected,agents.filter(a=>a.workspaceId===this.selected))
      }else{
        if(Date.now()-this.lastWorkspaces>30_000||!this.workspaces.length){
          const rows=await orca.plugin.request('pod.map.workspaces',undefined,{timeoutMs:15000});if(generation!==this.generation)return
          this.setWorkspaces(rows);this.lastWorkspaces=Date.now()
        }
        if(!this.selected){this.plan=null;this.showMessage('No workspace available. Open a project in Orca first.');return}
        const result=await orca.plugin.request('pod.map.read',{workspaceId:this.selected},{timeoutMs:15000})
        if(generation!==this.generation)return
        this.plan=result
      }
      this.render()
    }catch(e){if(generation===this.generation){this.showMessage(`Could not load Project Map: ${(e as Error).message}`);this.signature=''}}
    finally{if(generation===this.generation)this.loading=false}
  }
  private demoPlan(workspaceId:string, agents:PodAgent[]):ProjectMapSnapshot {
    const areas=parsePlan(PLAN_EXAMPLE), now=Date.now(), stats:Record<string,AreaStat>={}
    const team:MapAgent[]=agents.map((a,i)=>{
      const area=areas[i%areas.length].path, call=a.tools.at(-1)
      if(call&&call.detail&&['Read','Edit','Write'].includes(call.tool)){const edited=call.tool!=='Read';stats[area]={reads:edited?0:1,edits:edited?1:0,lastAt:call.at,lastBy:a.key,recent:[{file:call.detail,reads:edited?0:1,edits:edited?1:0,at:call.at}]}}
      return {id:a.key,name:agentName(a),status:a.state==='done'?'done':'running',area,doing:a.state==='blocked'||a.state==='waiting'?'Needs you':call?`${call.tool} ${call.detail??''}`:null,lastTool:call?.tool??null,tools:a.tools.length,startedAt:a.since,endedAt:a.state==='done'?a.since:null,trail:i>0?[areas[0].path,area]:[area]}
    })
    return {workspaceId,status:'ready',areas,stats,agents:team,tasks:[],problems:[],at:now,note:'Demo plan — simulated, no project files accessed.'}
  }
  private showMessage(text:string):void {
    this.progress.hidden=true;this.taskControls.hidden=true;this.message.hidden=false;this.message.textContent=text
    this.canvas.replaceChildren();el('map-wide-note').hidden=true
  }
  private render(force=false):void {
    if(!this.active)return
    const p=this.plan
    if(!p){this.showMessage('Reading workspace plan…');this.signature='';return}
    const width=Math.max(280,this.canvas.clientWidth||this.root.clientWidth)
    this.lastWidth=width
    const theme=document.documentElement.classList.contains('light')?'light':'dark'
    const signature=JSON.stringify([theme,p.workspaceId,p.status,p.note,p.areas,p.stats,p.agents,p.tasks,p.problems,width,[...this.folded],this.openedCard,this.showToolDetail,Math.floor(Date.now()/15000)])
    if(!force&&signature===this.signature)return
    this.signature=signature
    const areas=p.areas, totals=areas.reduce((a,c)=>({done:a.done+(c.tasks?.done??0),total:a.total+(c.tasks?.total??0),blocked:a.blocked+(c.tasks?.stuck??0),working:a.working+(c.tasks?.working??0)}),{done:0,total:0,blocked:0,working:0})
    const ready=p.status==='ready', count=areas.filter(a=>a.path!==UNPLANNED_AREA).length
    this.progress.hidden=!ready;this.message.hidden=ready;this.taskControls.hidden=!ready
    if(ready){
      const percent=totals.total?Math.round(totals.done/totals.total*100):0
      this.status.textContent=`${totals.done} of ${totals.total} tasks complete · ${count} ${count===1?'component':'components'}`
      this.percent.textContent=`${percent}%`;this.progressFill.style.width=`${percent}%`;this.track.setAttribute('aria-valuenow',String(percent));this.track.classList.toggle('complete',percent===100)
      el('map-working').textContent=String(totals.working);el('map-blocked').textContent=String(totals.blocked);el('map-todo').textContent=String(Math.max(0,totals.total-totals.done-totals.working-totals.blocked))
    }else this.showMessage(p.note??'No project plan.')
    const offered=TASK_GROUPS.filter(([s])=>s!=='working'&&areas.some(a=>a.taskList?.some(t=>t.state===s)))
    const foldSignature=JSON.stringify([offered,[...this.folded]])
    if(foldSignature!==this.foldSignature){
      this.foldSignature=foldSignature
      const focused=(document.activeElement as HTMLElement|null)?.dataset.fold
      const buttons=document.createDocumentFragment()
      for(const [state,label] of offered){const b=document.createElement('button');b.dataset.fold=state;b.textContent=`${this.folded.has(state)?'▾':'▸'} ${label}`;b.setAttribute('aria-pressed',String(this.folded.has(state)));b.addEventListener('click',()=>{if(this.folded.has(state))this.folded.delete(state);else this.folded.add(state);this.render(true)});buttons.append(b)}
      this.foldButtons.replaceChildren(buttons)
      if(focused)Array.from(this.foldButtons.querySelectorAll<HTMLButtonElement>('[data-fold]')).find(b=>b.dataset.fold===focused)?.focus({preventScroll:true})
    }
    const cardOptions=JSON.stringify(areas.map(a=>[a.path,a.title]))
    if(this.card.dataset.options!==cardOptions){this.card.dataset.options=cardOptions;this.card.replaceChildren(new Option('Expand a component…',''),new Option('All components','*'));for(const a of areas)this.card.add(new Option(a.title??a.path,a.path));if(this.openedCard!==''&&this.openedCard!=='*'&&!areas.some(a=>a.path===this.openedCard))this.openedCard='';this.card.value=this.openedCard}
    this.card.disabled=!areas.length
    const errors=p.problems.filter(i=>i.level==='error').length
    this.state.textContent=p.status==='ready'?errors?`Plan check · ${errors} ${errors===1?'error':'errors'}`:p.problems.length?`Plan check · ${p.problems.length} ${p.problems.length===1?'note':'notes'}`:'Plan check · passed':'Plan check'
    this.checksList.replaceChildren()
    if(!p.problems.length){const node=document.createElement('div');node.textContent=p.status==='ready'?'PLAN.md is sound.':p.note??'No readable plan.';this.checksList.append(node)}
    for(const problem of p.problems){const node=document.createElement('div');node.className=problem.level==='error'?'needs':'';node.textContent=`Line ${problem.line} · ${problem.level}: ${problem.text}`;this.checksList.append(node)}
    if(!ready)return
    const stats = this.showToolDetail?p.stats:Object.fromEntries(Object.entries(p.stats).map(([id,s])=>[id,{...s,lastFile:undefined,recent:[]}]))
    const agents=this.showToolDetail?p.agents:p.agents.map(a=>({...a,doing:a.doing==='Needs you'?'Needs you':a.doing?a.lastTool??'Working':null,file:null}))
    const tasks=this.showToolDetail?p.tasks:p.tasks.map(t=>({...t,what:t.kind}))
    const drawing=drawMap({areas,stats,agents,tasks,width,theme,now:Date.now(),unfolded:{states:[...this.folded],card:this.openedCard}})
    // All dynamic text is escaped by the original renderer. Only accept the SVG root from it.
    const doc=new DOMParser().parseFromString(drawing.source,'image/svg+xml'), svg=doc.documentElement
    if(svg.localName!=='svg'||doc.querySelector('parsererror')){this.showMessage('Could not render this plan.');return}
    const node=document.importNode(svg,true) as unknown as SVGSVGElement
    node.setAttribute('role','img');node.setAttribute('aria-label',drawing.alt);const wide=drawing.width>this.canvas.clientWidth+1
    node.style.maxWidth=wide?'none':'100%';node.style.height='auto';this.canvas.replaceChildren(node);el('map-wide-note').hidden=!wide
    if(this.motion.matches)node.pauseAnimations?.()
  }
}
