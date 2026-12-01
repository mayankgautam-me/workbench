import { assert, test } from 'orca/testing'
import { stationArt } from './operations-art'
import type { PodAgent, AgentOverview } from '../protocol'
const agent:PodAgent={key:'a',terminalId:null,workspaceId:'w',title:null,agent:'codex',state:'working',since:0,task:null,tools:[{terminalId:null,workspaceId:'w',agent:'codex',tool:'Read',detail:'<svg onload="evil">',at:0}]}
test('station artwork reflects state and safely escapes tool details',()=>{
 const art=stationArt(agent,undefined,true)
 assert.ok(art.includes('READ'));assert.ok(art.includes('&lt;svg'));assert.ok(!art.includes('<svg onload'));assert.ok(art.includes('ops-scanning'))
 assert.ok(!stationArt(agent,undefined,false).includes('&lt;svg'))
 assert.ok(stationArt({...agent,state:'waiting'},undefined,true).includes('INPUT NEEDED'))
 assert.ok(stationArt({...agent,state:'done'},undefined,true).includes('COMPLETE'))
 assert.ok(!art.includes('data-child='))
})
test('station draws only observed children, delegation requests, tasks and jobs',()=>{
 const details:AgentOverview={key:'a',observed:0,calls:[],delegations:[{id:'x',childId:'child',label:'Research',state:'reported-running',at:0,updated:0},{id:'y',childId:null,label:'Review',state:'requested',at:0,updated:0}],tasks:[{id:'t',title:'Task',state:'done',source:'agent-plan',updated:0}],jobs:[{id:'j',kind:'shell',what:'command',status:'running',area:null,startedAt:0,endedAt:null}]}
 const art=stationArt(agent,details,true)
 for(const marker of ['data-child="reported"','data-child="request"','data-task="done"','data-job="running"'])assert.ok(art.includes(marker))
})
