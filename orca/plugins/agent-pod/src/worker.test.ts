// Runs src/worker.ts's activate(orca) over a mock host.
import { assert, hostError, mockHost, mountWorker, test } from 'orca/testing'
import { shortToolName, toolDetail } from './tools'
import * as main from './worker'

const WORKSPACES = {
  workspaces: [
    { id: 'w1', kind: 'worktree', name: 'login-fix', project: 'web', path: '/p/web', branch: 'login-fix', hostId: 'local', status: { state: 'working', unread: false, terminalCount: 0, lastActivityAt: 1 } },
    { id: 'w2', kind: 'worktree', name: 'idle', project: 'web', path: '/p/idle', branch: 'idle', hostId: 'local', status: { state: 'inactive', unread: false, terminalCount: 0, lastActivityAt: null } },
    { id: 'w3', kind: 'folder', name: 'notes', project: null, path: '/p/notes', branch: null, hostId: 'local', status: { state: 'done', unread: false, terminalCount: 1, lastActivityAt: 1 } }
  ],
  truncated: false
}

function agentsFor(params: { workspaceId?: string }) {
  if (params.workspaceId === 'w1') {
    return {
      agents: [
        { terminalId: 't1', title: 'Fix login', agent: 'claude', state: 'working', stateStartedAt: 10, task: { title: 'Login bug' } },
        { terminalId: null, title: null, agent: 'codex', state: 'blocked', stateStartedAt: 20 }
      ]
    }
  }
  if (params.workspaceId === 'w2' || params.workspaceId === 'w3') return { agents: [] }
  throw hostError('invalid_params', 'no such workspace')
}

test('snapshots every workspace that has agents', async () => {
  const host = mockHost({ results: { 'workspace.list': WORKSPACES, 'agents.list': agentsFor } })
  const worker = await mountWorker(main, { host })
  const snapshot = await worker.request('pod.snapshot')
  assert.deepEqual(
    snapshot.workspaces,
    [{ id: 'w1', name: 'login-fix', project: 'web', branch: 'login-fix' }]
  )
  assert.equal(snapshot.agents.length, 2)
  assert.deepEqual(snapshot.agents[0], {
    key: 't1', terminalId: 't1', workspaceId: 'w1', title: 'Fix login', agent: 'claude',
    state: 'working', since: 10, task: 'Login bug', tools: []
  })
  assert.equal(snapshot.agents[1].key, 'w1#1')
  assert.equal(snapshot.agents[1].state, 'blocked')
  // Every workspace is queried, including those without terminals.
  assert.deepEqual(
    host.callsOf('agents.list').map((params) => (params as { workspaceId: string }).workspaceId),
    ['w1', 'w2', 'w3']
  )
  assert.deepEqual(worker.refusals, [])
  await worker.deactivate()
})

test('batches finished tool calls into one post and keeps them for the snapshot', async () => {
  const host = mockHost({ results: { 'workspace.list': WORKSPACES, 'agents.list': agentsFor } })
  const worker = await mountWorker(main, { host })
  const first = await worker.hooks.fire('agent.tool.after', {
    agent: 'claude', workspaceId: 'w1', terminalId: 't1', tool: 'Edit',
    input: { file_path: '/p/web/src/login.ts', old_string: 'a', new_string: 'b' }
  })
  assert.equal(first.kind, 'continue')
  await worker.hooks.fire('agent.tool.after', {
    agent: 'claude', workspaceId: 'w1', terminalId: 't1', tool: 'Bash', input: { command: 'pnpm test' }
  })
  assert.equal(worker.posts.length, 0)
  await new Promise((resolve) => setTimeout(resolve, 500))
  assert.equal(worker.posts.length, 1)
  const { calls } = worker.posts[0].payload as { calls: { tool: string; detail: string }[] }
  assert.deepEqual(calls.map((c) => [c.tool, c.detail]), [['Edit', 'login.ts'], ['Bash', 'pnpm test']])

  const snapshot = await worker.request('pod.snapshot')
  assert.deepEqual(snapshot.agents[0].tools.map((t) => t.tool), ['Edit', 'Bash'])
  await worker.deactivate()
})

test('tool details stay short and skip what they cannot read', () => {
  assert.equal(toolDetail({ file_path: 'C:\\code\\app\\main.rs' }), 'main.rs')
  assert.equal(toolDetail({ pattern: 'TODO' }), 'TODO')
  assert.equal(toolDetail({ url: 'https://docs.orca.dev/plugins' }), 'docs.orca.dev')
  assert.equal(toolDetail({ command: 'git   log\n --oneline --graph --decorate --all --since=yesterday' }), 'git log --oneline --graph --dec…')
  assert.equal(toolDetail({ todos: [] }), null)
  assert.equal(toolDetail(null), null)
  assert.equal(shortToolName('mcp__github__create_issue'), 'create_issue')
  assert.equal(shortToolName('Read'), 'Read')
})

test('navigation focuses a known terminal and opens a native agent workspace without resuming it', async () => {
  const host = mockHost({ results: { 'workspace.list': WORKSPACES, 'agents.list': agentsFor, 'terminal.focus': { focused: true }, 'workspace.open': { opened: true } } })
  const worker = await mountWorker(main, { host })
  await worker.request('pod.snapshot')
  assert.deepEqual(await worker.request('pod.navigate', { key: 't1' }), { opened: 'terminal' })
  assert.deepEqual(await worker.request('pod.navigate', { key: 'w1#1' }), { opened: 'workspace' })
  assert.deepEqual(await worker.request('pod.navigate', { key: 'not-known' }), { opened: 'missing' })
  assert.deepEqual(host.callsOf('terminal.focus'), [{ terminalId: 't1' }])
  assert.deepEqual(host.callsOf('workspace.open'), [{ workspaceId: 'w1' }])
  assert.deepEqual(worker.refusals, [])
  await worker.deactivate()
})
