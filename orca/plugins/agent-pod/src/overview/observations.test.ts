import { assert, test, mockHost, mountWorker } from 'orca/testing'
import { OverviewTracker } from './observations'
import type { PodAgent } from '../protocol'
import { mkdtemp,writeFile,rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import * as main from '../worker'
const a:PodAgent={key:'parent',terminalId:'t1',workspaceId:'w1',title:'Implement refresh',agent:'claude',state:'working',since:1,task:'Fix auth',tools:[]}
const actor={agent:'claude',workspaceId:'w1',terminalId:'t1'}
test('subagent requests, confirmed child IDs and explicitly reported lifecycle are distinct',()=>{
 const tracker=new OverviewTracker()
 tracker.before({...actor,tool:'Agent',input:{description:'Investigate race',prompt:'sensitive prompt'},callId:'a'},10)
 let result=tracker.snapshot([a])[0];assert.equal(result.delegations[0].state,'requested');assert.equal(result.delegations[0].childId,null);assert.equal(result.calls[0].state,'in-flight')
 tracker.after({...actor,tool:'Agent',input:{description:'Investigate race'},output:{agent_id:'child-1',status:'running'},callId:'a'},20)
 tracker.after({...actor,tool:'wait_agent',input:{id:'child-1'},output:{status:{'child-1':{status:'completed'}}},callId:'w'},30)
 tracker.after({...actor,tool:'Task',input:{description:'Review edge cases'},output:{},callId:'b'},40)
 tracker.after({...actor,tool:'spawn_agent',input:{description:'Check logs'},output:{isError:true},callId:'c'},50)
 result=tracker.snapshot([a])[0];assert.equal(result.delegations.find(d=>d.childId==='child-1')?.state,'reported-complete');assert.equal(result.delegations.find(d=>d.label==='Review edge cases')?.state,'returned');assert.equal(result.delegations.find(d=>d.label==='Check logs')?.state,'failed');assert.ok(!JSON.stringify(result).includes('sensitive prompt'))
})
test('background jobs and recent calls preserve reported status and redact credentials',()=>{
 const tracker=new OverviewTracker()
 tracker.before({...actor,tool:'Bash',input:{command:'API_KEY=topsecret npm test'},callId:'a'},10)
 tracker.after({...actor,tool:'Bash',input:{command:'API_KEY=topsecret npm test'},output:{backgroundTaskId:'job1'},callId:'a'},20)
 tracker.after({...actor,tool:'TaskOutput',input:{task_id:'job1'},output:{status:'completed'},callId:'b'},30)
 const result=tracker.snapshot([a])[0];assert.equal(result.jobs[0].id,'job1');assert.equal(result.jobs[0].status,'done');assert.equal(result.observed,2);assert.ok(!JSON.stringify(result).includes('topsecret'))
})
test('ambiguous native tool events are not assigned to the wrong agent',()=>{
 const tracker=new OverviewTracker();tracker.after({agent:'claude',workspaceId:'w1',tool:'Read',input:{file_path:'test.ts'}},10)
 const one={...a,terminalId:null},two={...one,key:'second'}
 assert.deepEqual(tracker.snapshot([one,two]).map(x=>x.observed),[0,0]);assert.equal(tracker.snapshot([one])[0].observed,1)
})
test('worker overview returns real workspace plan progress and attributed events',async()=>{
 const root=await mkdtemp(join(tmpdir(),'agent-pod-overview-'))
 try{
  await writeFile(join(root,'PLAN.md'),'## Web {#web}\nfiles: [src/**]\n- [x] Done {#one}\n- [~] Implement UI {#two}\n- [!] Fix blocker {#three}\n')
  const host=mockHost({results:{'workspace.list':{workspaces:[{id:'w1',kind:'folder',name:'web',project:'web',path:root,branch:null,hostId:'local'}],truncated:false},'agents.list':{agents:[{terminalId:'t1',agent:'claude',title:'Test',state:'working',stateStartedAt:1,task:{title:'UI'}}]}}})
  const worker=await mountWorker(main,{host});await worker.request('pod.snapshot')
  await worker.hooks.fire('agent.tool.before',{...actor,tool:'Agent',input:{description:'Review UI'},callId:'a'})
  await worker.hooks.fire('agent.tool.after',{...actor,tool:'Agent',input:{description:'Review UI'},output:{agentId:'child',status:'running'},callId:'a'})
  const overview=await worker.request('pod.overview.read',{workspaceIds:['w1']});assert.equal(overview.agents[0].delegations[0].childId,'child');assert.equal(overview.workspaces[0].done,1);assert.equal(overview.workspaces[0].total,3);assert.equal(overview.workspaces[0].working,1);assert.equal(overview.workspaces[0].blocked,1);assert.equal(overview.workspaces[0].preview[0].state,'stuck');await worker.deactivate()
 }finally{await rm(root,{recursive:true,force:true})}
})

test('reported agent plans, task-tool updates and Codex shell jobs are shown without guessing',()=>{
 const tracker=new OverviewTracker()
 tracker.after({...actor,tool:'functions.update_plan',input:{plan:[{step:'Inspect files',status:'completed'},{step:'Implement fix',status:'in_progress'}]},output:{},callId:'plan'},10)
 tracker.after({...actor,tool:'TaskCreate',input:{subject:'Review output'},output:{taskId:'7'},callId:'task'},20)
 tracker.after({...actor,tool:'TaskUpdate',input:{taskId:'7',status:'completed'},output:{},callId:'update'},30)
 tracker.after({...actor,tool:'exec_command',input:{cmd:'npm test'},output:{session_id:42},callId:'exec'},40)
 tracker.after({...actor,tool:'write_stdin',input:{session_id:42},output:{exit_code:1},callId:'poll'},50)
 const info=tracker.snapshot([a])[0];assert.equal(info.tasks.length,3);assert.equal(info.tasks.find(t=>t.id==='7')?.title,'Review output');assert.equal(info.tasks.find(t=>t.id==='7')?.state,'done');assert.equal(info.tasks.find(t=>t.title==='Implement fix')?.state,'working');assert.equal(info.jobs.find(j=>j.id==='shell:42')?.status,'failed')
 tracker.after({...actor,tool:'TodoWrite',input:{todos:[{content:'New task',status:'pending'}]},callId:'replace'},60)
 assert.deepEqual(tracker.snapshot([a])[0].tasks.filter(t=>t.source==='agent-plan').map(t=>t.title),['New task'])
})
