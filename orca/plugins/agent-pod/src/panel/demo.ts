// A made-up pod for the "Demo pod" setting: three workspaces, six agents that change state and
// call tools on their own, so every state can be seen without real agents running.
import type { PodAgent, PodState, PodWorkspace, ToolCall } from '../protocol'
import type { Pod } from './pod'

const WORKSPACES: PodWorkspace[] = [
  { id: 'demo-web', name: 'login-fix', project: 'web', branch: 'login-fix' },
  { id: 'demo-api', name: 'ingest-v2', project: 'api', branch: 'ingest-v2' },
  { id: 'demo-docs', name: 'docs', project: 'site', branch: 'main' }
]

const AGENTS: [string, string, string, PodState][] = [
  ['demo-web', 'claude', 'Fix session refresh', 'working'],
  ['demo-web', 'codex', 'Write login tests', 'blocked'],
  ['demo-api', 'claude', 'Batch ingest', 'working'],
  ['demo-api', 'claude', 'Review migrations', 'done'],
  ['demo-api', 'opencode', 'Profile queue', 'working'],
  ['demo-docs', 'claude', 'Changelog 0.4', 'working']
]

const TOOLS: [string, string | null][] = [
  ['Read', 'session.ts'],
  ['Read', 'auth/refresh.ts'],
  ['Edit', 'session.ts'],
  ['Edit', 'ingest/batch.go'],
  ['Write', 'CHANGELOG.md'],
  ['Bash', 'pnpm test auth'],
  ['Bash', 'go test ./ingest/...'],
  ['Bash', 'git diff --stat'],
  ['Grep', 'refreshToken'],
  ['Glob', '**/*.sql'],
  ['WebFetch', 'docs.temporal.io'],
  ['Task', 'Explore queue code'],
  ['TodoWrite', null]
]

const pick = <T>(list: T[]): T => list[Math.floor(Math.random() * list.length)]

export function startDemo(pod: Pod): () => void {
  const now = Date.now()
  const agents: PodAgent[] = AGENTS.map(([workspaceId, agent, title, state], i) => ({
    key: `demo-${i}`,
    terminalId: `demo-${i}`,
    workspaceId,
    title,
    agent,
    state,
    since: now - (30 + i * 47) * 1000,
    task: null,
    tools: []
  }))
  pod.setData(WORKSPACES, agents)

  const nextChange = new Map(agents.map((a) => [a.key, now + 6000 + Math.random() * 12000]))
  const timer = setInterval(() => {
    const t = Date.now()
    for (const a of agents) {
      if (t >= (nextChange.get(a.key) ?? 0)) {
        const roll = Math.random()
        const next: PodState =
          a.state === 'working' ? (roll < 0.25 ? 'waiting' : roll < 0.55 ? 'done' : 'working') : 'working'
        nextChange.set(a.key, t + (next === 'working' ? 9000 : 7000) + Math.random() * 12000)
        if (next !== a.state) {
          a.state = next
          a.since = t
          pod.setState(a.key, next, t)
        }
      }
      if (a.state === 'working' && Math.random() < 0.22) {
        const [tool, detail] = pick(TOOLS)
        const call: ToolCall = { terminalId: a.terminalId, workspaceId: a.workspaceId, agent: a.agent ?? 'claude', tool, detail, at: t }
        pod.toolCall(call)
      }
    }
  }, 500)
  return () => clearInterval(timer)
}
