import { assert, test } from 'orca/testing'
import type { PodAgent, PodWorkspace } from '../protocol'
import { matches, sortAgents } from './navigator'
const workspace: PodWorkspace = { id: 'w', name: 'auth', project: 'web', branch: 'fix-auth' }
const a: PodAgent = { key:'c', terminalId:null, workspaceId:'w', title:'Fix login', agent:'codex', state:'working', since:10, task:'Refresh token', tools:[] }
const b: PodAgent = { ...a, key:'b', title:'Review', state:'blocked', since:20 }
test('search combines agent, task, workspace, and attention filters', () => {
  assert.equal(matches(a, workspace,{ query:'codex refresh WEB', workspace:'w',state:'working' }),true)
  assert.equal(matches(a, workspace,{ query:'', workspace:'other',state:'all' }),false)
  assert.equal(matches(a, workspace,{ query:'', workspace:'',state:'needs' }),false)
  assert.deepEqual(sortAgents([a,b]).map(x=>x.key),['b','c'])
})
test('pod filters do not remove agent data and reset clears demo state', async () => {
  const { Pod } = await import('./pod')
  const pod = new Pod(); pod.setData([workspace],[a,b]); pod.setVisible(new Set(['b']))
  assert.equal(pod.size,1); assert.equal(pod.allAgents.length,2); assert.equal(pod.counts().needs,1)
  pod.setState('b','done',40); pod.setData([workspace],[a,b]); assert.equal(pod.agent('b')?.state,'done')
  pod.setVisible(null); assert.equal(pod.size,2); pod.clear(); assert.equal(pod.size,0)
})
