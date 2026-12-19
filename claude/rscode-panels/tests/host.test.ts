// The parts that talk to the editor, against a stand-in for its API: what each tab reads, when it
// reads again, what it opens and what it refuses.

import { afterAll, beforeAll, expect, mock, test } from 'bun:test'
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

import type { ToGraph, ToMap } from '../src/core/messages.ts'
import type { ExtensionContext } from 'vscode'

type Heard = (m: unknown) => void
const base = realpathSync(mkdtempSync(join(tmpdir(), 'claude-panels-host-')))
const root = join(base, 'repo')
const none = { dispose() {} }
const commands: unknown[][] = []
const shown: string[] = []
class Uri {
  constructor(readonly scheme: string, readonly path: string, readonly query = '') {}
  get fsPath() { return this.path }
  toString() { return `${this.scheme}:${this.path}?${this.query}` }
  static file = (p: string) => new Uri('file', p)
  static from = (o: { scheme: string; path: string; query?: string }) => new Uri(o.scheme, o.path, o.query)
  static joinPath = (u: Uri, ...more: string[]) => new Uri(u.scheme, join(u.path, ...more))
}
const makePanel = () => {
  let heard: Heard = () => undefined
  let closed = () => undefined as void
  const sent: (ToGraph | ToMap)[] = []
  return {
    sent, say: (m: unknown) => heard(m), visible: true, title: '', reveals: 0, reveal() { this.reveals += 1 }, dispose: () => closed(),
    onDidDispose: (f: () => void) => { closed = f; return none }, onDidChangeViewState: () => none,
    webview: { html: '', options: {}, cspSource: 'vscode-resource:', asWebviewUri: (u: Uri) => u, postMessage: (m: ToGraph | ToMap) => { sent.push(m); return Promise.resolve(true) }, onDidReceiveMessage: (f: Heard) => { heard = f; return none } },
  }
}
let panel = makePanel()
let panels = 0
const items: { id: string; text: string; isShown: boolean; color?: string; show(): void; hide(): void; dispose(): void }[] = []
mock.module('vscode', () => ({
  Uri,
  ViewColumn: { Active: -1 }, StatusBarAlignment: { Left: 1, Right: 2 },
  RelativePattern: class { constructor(readonly baseUri: Uri, readonly pattern: string) {} },
  MarkdownString: class { constructor(readonly value: string) {} },
  commands: { executeCommand: (...all: unknown[]) => { commands.push(all); return Promise.resolve() } },
  workspace: {
    workspaceFolders: [{ uri: Uri.file(root), name: 'repo', index: 0 }], getWorkspaceFolder: () => undefined,
    registerTextDocumentContentProvider: () => none,
    createFileSystemWatcher: () => ({ ...none, onDidChange: () => none, onDidCreate: () => none, onDidDelete: () => none }),
  },
  window: {
    activeTextEditor: undefined,
    showInformationMessage: (text: string) => { shown.push(text) },
    createWebviewPanel: () => { panels += 1; panel = makePanel(); return panel },
    createStatusBarItem: (id: string) => { const item = { id, text: '', isShown: false, show() { this.isShown = true }, hide() { this.isShown = false }, dispose() {} }; items.push(item); return item },
  },
}))
const { GraphTab } = await import('../src/host/graphTab.ts')
const { MapTab } = await import('../src/host/mapTab.ts')
const { StatusBar } = await import('../src/host/statusBar.ts')
const { SessionStore } = await import('../src/core/sessions.ts')
const context = { extensionUri: Uri.file('/ext') } as unknown as ExtensionContext

const git = (...args: string[]) => execFileSync('git', ['-c', 'user.name=T', '-c', 'user.email=t@example.invalid', '-c', 'commit.gpgsign=false', ...args], { cwd: root, encoding: 'utf8' }).trim()
const until = async <T>(find: () => T | undefined | false, ms = 8000): Promise<T> => {
  for (const end = Date.now() + ms; Date.now() < end; await Bun.sleep(25)) { const got = find(); if (got) return got }
  throw new Error('it did not happen')
}
const last = <K extends string>(type: K) => panel.sent.filter(m => m.type === type).at(-1) as Extract<ToGraph | ToMap, { type: K }> | undefined

beforeAll(() => {
  mkdirSync(root)
  git('init', '-q', '-b', 'main')
  writeFileSync(join(root, 'a.txt'), 'one\n')
  writeFileSync(join(root, 'PLAN.md'), '# p\n\n## App {#app}\nfiles: [a.txt, PLAN.md]\n- [ ] Next\n')
  git('add', '-A')
  git('commit', '-q', '-m', 'First')
})
afterAll(() => rmSync(base, { recursive: true, force: true }))

test('the graph tab: one tab, read on ready, read again when git moves, actions checked', async () => {
  const tab = new GraphTab(context)
  await tab.open()
  await tab.open()
  expect([panels, panel.reveals]).toEqual([1, 1])
  expect(panel.webview.html).toContain("default-src 'none'")
  panel.say({ type: 'ready', root: '', view: {} })
  const first = (await until(() => last('repo'))).repo
  expect(first.commits.map(c => c.subject)).toEqual(['First'])
  const hash = first.commits[0]?.hash ?? ''

  await Bun.sleep(400)
  git('tag', 'v1')
  expect((await until(() => last('repo')?.repo.refs.some(r => r.name === 'v1') && last('repo'))).type).toBe('repo')
  // Nothing moves now: its own reading must not set it off again.
  await Bun.sleep(700)
  const count = panel.sent.length
  await Bun.sleep(900)
  expect(panel.sent.length).toBe(count)

  panel.say({ type: 'detail', hash, against: null })
  expect((await until(() => last('detail'))).detail.files.map(f => f.path)).toEqual(['PLAN.md', 'a.txt'])
  panel.say({ type: 'file', hash, against: null, index: 1 })
  const diff = await until(() => commands.find(c => c[0] === 'vscode.diff'))
  expect(await tab.provideTextDocumentContent(diff[1] as never)).toBe('')
  expect(await tab.provideTextDocumentContent(diff[2] as never)).toBe('one\n')
  expect(await tab.provideTextDocumentContent(Uri.from({ scheme: 'x', path: '/a.txt', query: JSON.stringify({ root: '/', rev: hash }) }) as never)).toBe('')

  const ask = { id: 'tag', target: { kind: 'commit', hash }, input: 'v2', at: hash, shown: `git tag v2 ${hash}` }
  panel.say({ type: 'run', ask: { ...ask, input: '-d' } })
  expect((await until(() => last('said'))).said.title).toBe('Nothing was run')
  panel.say({ type: 'run', ask })
  await until(() => last('said')?.said.title === 'Tag: done')
  expect(git('tag')).toBe('v1\nv2')
  tab.dispose()
}, 30_000)

test('the map tab without a session, and after PLAN.md changes', async () => {
  const tab = new MapTab(context, new SessionStore(join(base, 'data')))
  tab.open()
  panel.say({ type: 'ready', root: '' })
  expect((await until(() => last('map'))).areas.map(a => [a.path, a.files])).toEqual([['app', 2]])
  writeFileSync(join(root, 'PLAN.md'), '# p\n\n## App {#app}\nfiles: [a.txt, PLAN.md]\n- [x] Next\n')
  // The five-second beat alone sees it too.
  tab.update()
  await until(() => last('map')?.areas[0]?.tasks?.done === 1)
  tab.dispose()
})

test('the status bar: the buttons, and the live session\'s figures', async () => {
  const store = new SessionStore(join(base, 'data'))
  store.announce()
  const bar = new StatusBar(store)
  bar.update()
  await bar.findRepos()
  const on = () => items.filter(i => i.isShown).map(i => i.text)
  expect(on()).toEqual(['$(git-branch) Graph', '$(project) Map'])
  writeFileSync(join(base, 'data', 's.band.json'), JSON.stringify({ v: 1, sessionId: 's', root, at: Date.now(), tint: null, usage: { pct: 93, tokens: 1, window: 2, usd: 1.5, limits: [] }, last: null, agents: [], tasks: [] }))
  store.scan()
  bar.update()
  expect(on()).toEqual(['CTX 93%', '$1.50', '$(git-branch) Graph', '$(project) Map'])
  bar.update(Date.now() + 61_000)
  expect(on()).toEqual(['$(git-branch) Graph', '$(project) Map'])
})
