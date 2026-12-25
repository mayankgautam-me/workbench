// The parts that talk to the editor, against a stand-in for its API: what the map reads and when it
// reads again, and what the status bar shows.

import { afterAll, beforeAll, expect, mock, test } from 'bun:test'
import { execFileSync } from 'node:child_process'
import { mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

import type { ToMap } from '../src/core/messages.ts'
import type { ExtensionContext } from 'vscode'

type Heard = (m: unknown) => void
const base = realpathSync(mkdtempSync(join(tmpdir(), 'claude-panels-host-')))
const root = join(base, 'repo')
const none = { dispose() {} }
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
  const sent: (ToMap)[] = []
  return {
    sent, say: (m: unknown) => heard(m), visible: true, title: '', reveals: 0, reveal() { this.reveals += 1 }, dispose: () => closed(),
    onDidDispose: (f: () => void) => { closed = f; return none }, onDidChangeViewState: () => none,
    webview: { html: '', options: {}, cspSource: 'vscode-resource:', asWebviewUri: (u: Uri) => u, postMessage: (m: ToMap) => { sent.push(m); return Promise.resolve(true) }, onDidReceiveMessage: (f: Heard) => { heard = f; return none } },
  }
}
let panel = makePanel()
let panels = 0
const ran: string[] = []
let known: string[] = []
const registered = new Map<string, () => unknown>()
const items: { id: string; text: string; isShown: boolean; color?: string; show(): void; hide(): void; dispose(): void }[] = []
class TabInputText { constructor(readonly uri: Uri) {} }
type FakeTab = { input: unknown; isActive: boolean; isDirty: boolean; isPreview: boolean; group: { viewColumn: number } }
let tabs: FakeTab[] = []
let tabsChanged: (e: { opened: FakeTab[]; changed: FakeTab[]; closed: FakeTab[] }) => void = () => undefined
let hasPreview = true
const openedWith: unknown[][] = []
mock.module('vscode', () => ({
  Uri, TabInputText,
  extensions: { getExtension: () => hasPreview ? {} : undefined },
  ViewColumn: { Active: -1 }, StatusBarAlignment: { Left: 1, Right: 2 },
  RelativePattern: class { constructor(readonly baseUri: Uri, readonly pattern: string) {} },
  MarkdownString: class { constructor(readonly value: string) {} },
  ThemeColor: class { constructor(readonly id: string) {} },
  commands: {
    executeCommand: (id: string, ...args: unknown[]) => { ran.push(id); if (id === 'vscode.openWith') openedWith.push(args); return Promise.resolve() },
    getCommands: () => Promise.resolve(known),
    registerCommand: (id: string, f: () => unknown) => { registered.set(id, f); return none },
  },
  workspace: {
    workspaceFolders: [{ uri: Uri.file(root), name: 'repo', index: 0 }], getWorkspaceFolder: () => undefined,
    registerTextDocumentContentProvider: () => none,
    createFileSystemWatcher: () => ({ ...none, onDidChange: () => none, onDidCreate: () => none, onDidDelete: () => none }),
  },
  window: {
    activeTextEditor: undefined,
    tabGroups: {
      get all() { return [{ tabs }] },
      onDidChangeTabs: (f: typeof tabsChanged) => { tabsChanged = f; return none },
      close: (gone: FakeTab[]) => { tabs = tabs.filter(t => !gone.includes(t)); return Promise.resolve(true) },
    },
    showInformationMessage: (text: string) => { shown.push(text) },
    createWebviewPanel: () => { panels += 1; panel = makePanel(); return panel },
    createStatusBarItem: (id: string) => { const item = { id, text: '', isShown: false, show() { this.isShown = true }, hide() { this.isShown = false }, dispose() {} }; items.push(item); return item },
  },
}))
const { MapTab } = await import('../src/host/mapTab.ts')
const { StatusBar } = await import('../src/host/statusBar.ts')
const { SessionStore } = await import('../src/core/sessions.ts')
const context = { extensionUri: Uri.file('/ext') } as unknown as ExtensionContext

const git = (...args: string[]) => execFileSync('git', ['-c', 'user.name=T', '-c', 'user.email=t@example.invalid', '-c', 'commit.gpgsign=false', ...args], { cwd: root, encoding: 'utf8' }).trim()
const until = async <T>(find: () => T | undefined | false, ms = 8000): Promise<T> => {
  for (const end = Date.now() + ms; Date.now() < end; await Bun.sleep(25)) { const got = find(); if (got) return got }
  throw new Error('it did not happen')
}
const last = <K extends string>(type: K) => panel.sent.filter(m => m.type === type).at(-1) as Extract<ToMap, { type: K }> | undefined

beforeAll(() => {
  mkdirSync(root)
  git('init', '-q', '-b', 'main')
  writeFileSync(join(root, 'a.txt'), 'one\n')
  writeFileSync(join(root, 'PLAN.md'), '# p\n\n## App {#app}\nfiles: [a.txt, PLAN.md]\n- [ ] Next\n')
  git('add', '-A')
  git('commit', '-q', '-m', 'First')
})
afterAll(() => rmSync(base, { recursive: true, force: true }))

test('the map tab without a session, and after PLAN.md changes', async () => {
  const tab = new MapTab(context, new SessionStore(join(base, 'data')))
  tab.open()
  tab.open()
  expect([panels, panel.reveals]).toEqual([1, 1])
  expect(panel.webview.html).toContain("default-src 'none'")
  panel.say({ type: 'ready', root: '' })
  expect((await until(() => last('map'))).areas.map(a => [a.path, a.files])).toEqual([['app', 2]])
  writeFileSync(join(root, 'PLAN.md'), '# p\n\n## App {#app}\nfiles: [a.txt, PLAN.md]\n- [x] Next\n')
  // The five-second beat alone sees it too.
  tab.update()
  await until(() => last('map')?.areas[0]?.tasks?.done === 1)
  tab.dispose()
})

test('the status bar: the button, and the live session\'s figures', async () => {
  const store = new SessionStore(join(base, 'data'))
  store.announce()
  const bar = new StatusBar(store)
  bar.update()
  const on = () => items.filter(i => i.isShown).map(i => i.text)
  // The three bars at the left always show; the right's only with figures, and not after a colour that is not there.
  expect(on()).toEqual(['$(project) Map', '│', '│', '│'])
  writeFileSync(join(base, 'data', 's.band.json'), JSON.stringify({ v: 1, sessionId: 's', root, at: Date.now(), tint: null, usage: { pct: 93, tokens: 1, window: 2, usd: 1.5, limits: [] }, last: null, agents: [], tasks: [] }))
  store.scan()
  bar.update()
  expect(on()).toEqual(['CTX 93%', '$1.50', '$(project) Map', '│', '│', '│', '│'])
  bar.update(Date.now() + 61_000)
  expect(on()).toEqual(['$(project) Map', '│', '│', '│'])
  bar.dispose()
})

test('the new Claude session button: a status bar item, and Claude Code\'s own command', async () => {
  const { ClaudeButton, NEW_SESSION } = await import('../src/host/claudeButton.ts')
  const button = new ClaudeButton()
  const item = items.find(i => i.id === 'workbenchPanels.newClaude')
  expect(item?.isShown).toBe(true)
  expect(item?.text).toBe('$(add) Claude')
  const press = registered.get(NEW_SESSION)
  known = []
  await press?.()
  expect(ran).not.toContain('claude-vscode.editor.open')
  expect(shown.at(-1)).toContain('Claude Code is not installed')
  known = ['claude-vscode.editor.open']
  await press?.()
  expect(ran).toContain('claude-vscode.editor.open')
  button.dispose()
})

test('an image opened as text is swapped for its picture, and nothing else is', async () => {
  const { ImageTabs } = await import('../src/host/imageTabs.ts')
  const images = new ImageTabs()
  const tab = (uri: Uri, more: Partial<FakeTab> = {}): FakeTab => ({ input: new TabInputText(uri), isActive: true, isDirty: false, isPreview: false, group: { viewColumn: 2 }, ...more })
  const open = async (t: FakeTab) => { tabs = [t]; tabsChanged({ opened: [t], changed: [], closed: [] }); await Bun.sleep(5); return tabs.length }

  const shot = Uri.file('/tmp/shots/Shot 1.PNG')
  expect(await open(tab(shot))).toBe(0)
  expect(openedWith).toEqual([[shot, 'imagePreview.previewEditor', { viewColumn: 2, preview: false, preserveFocus: false }]])

  for (const kept of [tab(Uri.file('/tmp/a.svg')), tab(Uri.file('/tmp/png')), tab(new Uri('git', '/tmp/a.png')), tab(shot, { isDirty: true }), tab(shot, { input: { uri: shot } })])
    expect(await open(kept)).toBe(1)
  // Without the Media Preview extension there is nothing to swap it for.
  hasPreview = false
  expect(await open(tab(shot))).toBe(1)
  expect(openedWith.length).toBe(1)
  images.dispose()
})
