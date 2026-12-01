import { assert, test, mockHost, mountWorker } from 'orca/testing'
import { mkdtemp, writeFile, rm, symlink } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { parsePlan, lintPlan, rankAreas, resolveArea, UNPLANNED_AREA } from './core'
import { drawMap } from './draw'
import { ProjectMapTracker } from './tracker'
import { PlanReader } from './reader'
import type { PodAgent } from '../protocol'
import * as main from '../worker'
const PLAN=`# Project
## API {#api}
tech: Go
files: [api/**]
- [x] Sessions {#session}
- [~] Rate limits {#limits}
## Web {#web}
tech: TypeScript
files: [web/**]
needs: [api]
- [!] Gateway {#gateway}
- [ ] Dashboard {#dashboard}
`
const a:PodAgent={key:'agent',terminalId:'t1',workspaceId:'w',title:'Engineering',agent:'claude',state:'working',since:10,task:null,tools:[]}
const tool={agent:'claude',workspaceId:'w',terminalId:'t1'}
test('original Claude plan parser and graph renderer preserve milestones, dependency rank, task folds and escaping',()=>{
 const areas=parsePlan(PLAN);assert.equal(lintPlan(PLAN).length,0);assert.deepEqual(areas[0].tasks,{done:1,working:1,stuck:0,total:2});assert.equal(rankAreas(areas).get('web'),1);assert.equal(resolveArea('api/session.go',areas),'api');assert.equal(resolveArea('README.md',areas),UNPLANNED_AREA)
 const wide=drawMap({areas,stats:{},agents:[],width:1000,now:100,unfolded:{states:['todo','stuck','done'],card:''}});assert.ok(wide.source.includes('Dashboard'));assert.ok(wide.source.includes('Rate limits'));assert.ok(wide.source.includes('marker-end="url(#arrow)"'))
 const narrow=drawMap({areas:[...areas,{path:'evil',title:'<script>alert(1)</script>',files:0}],stats:{},agents:[],width:380});assert.ok(!narrow.source.includes('<script>'));assert.ok(narrow.source.includes('&lt;script&gt;'))
 const light=drawMap({areas,stats:{},agents:[],width:380,theme:'light'});assert.ok(light.source.includes('#ffffff'));assert.ok(light.source.includes('#216a50'))
})
test('tool before/after sets activity, files, movement, unplanned cards, failure and task lifecycle',()=>{
 const tracker=new ProjectMapTracker(), areas=parsePlan(PLAN)
 tracker.before({...tool,tool:'Read',input:{file_path:'/p/api/session.go'},callId:'1'},20)
 let live=tracker.snapshot('/p','w',areas,[a]);assert.equal(live.agents[0].area,'api');assert.equal(live.agents[0].doing,'Read session.go');assert.equal(live.agents[0].file,'api/session.go')
 tracker.after({...tool,tool:'Read',input:{file_path:'/p/api/session.go'},callId:'1'},30)
 tracker.before({...tool,tool:'apply_patch',input:{patch:'*** Update File: web/page.ts\n*** End Patch'},callId:'2'},40)
 tracker.after({...tool,tool:'apply_patch',input:{patch:'*** Update File: web/page.ts\n*** End Patch'},callId:'2'},50)
 tracker.after({...tool,tool:'Edit',input:{file_path:'web/fail.ts'},output:{isError:true},callId:'3'},60)
 tracker.after({...tool,tool:'Read',input:{file_path:'/other/private.ts'},callId:'4'},70)
 tracker.after({...tool,tool:'Read',input:{file_path:'README.md'},callId:'5'},80)
 tracker.after({...tool,tool:'Bash',input:{command:'go test ./api/...'},output:{backgroundTaskId:'b1'},callId:'6'},90)
 tracker.after({...tool,tool:'TaskStop',input:{task_id:'b1'},callId:'7'},100)
 live=tracker.snapshot('/p','w',areas,[a]);assert.equal(live.stats.api.reads,2);assert.equal(live.stats.web.edits,1);assert.equal(live.stats.web.recent?.[0].file,'web/page.ts');assert.ok(live.agents[0].trail?.includes('web'));assert.equal(live.unplanned,true);assert.equal(live.tasks[0].status,'stopped');assert.equal(live.tasks[0].area,'api')
 assert.equal(tracker.snapshot('/p','another',areas,[]).agents.length,0)
})
test('reads only the selected root plan, checks malformed plans and refuses outside symlinks', async()=>{
 const root=await mkdtemp(join(tmpdir(),'agent-pod-plan-'))
 try{const reader=new PlanReader();assert.equal((await reader.read(root)).status,'missing');await writeFile(join(root,'PLAN.md'),'# Bad');assert.equal((await reader.read(root)).status,'invalid');await writeFile(join(root,'PLAN.md'),PLAN);assert.equal((await reader.read(root)).areas.length,2);await rm(join(root,'PLAN.md'),{recursive:false,force:true});await symlink('/etc/hosts',join(root,'PLAN.md'));assert.equal((await reader.read(root)).status,'unavailable')}finally{await rm(root,{recursive:true,force:true})}
})
test('worker project map supports local workspaces, does not read remote paths, and follows live tools',async()=>{
 const root=await mkdtemp(join(tmpdir(),'agent-pod-worker-'))
 try{await writeFile(join(root,'PLAN.md'),PLAN);const rows=[{id:'w',kind:'folder',name:'demo',project:'demo',path:root,branch:null,hostId:'local'},{id:'r',kind:'folder',name:'remote',project:null,path:root,branch:null,hostId:'ssh:remote'}];const host=mockHost({results:{'workspace.list':{workspaces:rows,truncated:false},'agents.list':{agents:[{terminalId:'t1',title:'Claude',agent:'claude',state:'working',stateStartedAt:10}]}}});const worker=await mountWorker(main,{host});const list=await worker.request('pod.map.workspaces');assert.deepEqual(list.map(w=>w.local),[true,false]);assert.equal((await worker.request('pod.map.read',{workspaceId:'r'})).status,'unavailable');await worker.hooks.fire('agent.tool.before',{...tool,tool:'Read',input:{file_path:'api/test.go'}});const active=await worker.request('pod.map.read',{workspaceId:'w'});assert.equal(active.status,'ready');assert.equal(active.agents[0].doing,'Read test.go');await worker.hooks.fire('agent.tool.after',{...tool,tool:'Read',input:{file_path:'api/test.go'}});const ended=await worker.request('pod.map.read',{workspaceId:'w'});assert.equal(ended.stats.api.reads,1);assert.equal(ended.agents[0].doing,null);await worker.deactivate()}finally{await rm(root,{recursive:true,force:true})}
})
