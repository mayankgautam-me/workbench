// The git graph's tab: it reads the repository while the tab can be seen, answers the page, and
// is the only side that runs git.

import { statSync, watch } from 'node:fs'
import type { FSWatcher } from 'node:fs'
import { basename, join, relative } from 'node:path'
import * as vscode from 'vscode'

import { VIEW } from '../core/git-view.ts'
import type { View } from '../core/git-view.ts'
import { commonDir, fileAt, isGraphFile, readDetail, readRepo, runAction, runGit, topLevel } from '../core/git.ts'
import type { DetailRead, RepoRead, Said } from '../core/git.ts'
import { parseGraphMessage } from '../core/messages.ts'
import type { FromGraph, ToGraph } from '../core/messages.ts'
import { folders, foldersByUse, pageOptions, setPage, soon } from './common.ts'

export const GRAPH_TYPE = 'workbenchPanels.graph'
const SCHEME = 'workbench-panels-git'
const NO_REPO = 'This folder is not in a git repository, so there is no graph to show.'

export class GraphTab implements vscode.Disposable, vscode.TextDocumentContentProvider {
  private panel: vscode.WebviewPanel | null = null
  private root: string | null = null
  private view: View = VIEW
  private read: RepoRead | null = null
  private detail: DetailRead | null = null
  private sent = ''
  private isDirty = true
  private isReading = false
  private isBusy = false
  private watching: vscode.Disposable[] = []
  private watchedRoot: string | null = null
  // Only these repositories' files are served to the diff editor.
  private readonly served = new Set<string>()
  private readonly reload = soon(() => void this.load())
  private readonly owned: vscode.Disposable[]

  constructor(private readonly context: vscode.ExtensionContext) {
    this.owned = [vscode.workspace.registerTextDocumentContentProvider(SCHEME, this)]
  }

  dispose() {
    this.panel?.dispose()
    this.unwatch()
    this.reload.dispose()
    for (const d of this.owned) d.dispose()
  }

  /** Shows the tab, the one already open where there is one; `folder` picks the repository. */
  async open(folder?: string) {
    const root = await this.pick(folder)
    if (!root) return void vscode.window.showInformationMessage(NO_REPO)
    if (this.panel) {
      this.panel.reveal()
      if (folder && root !== this.root) this.setRoot(root)
      return
    }
    this.root = root
    this.attach(vscode.window.createWebviewPanel(GRAPH_TYPE, 'Git graph', vscode.ViewColumn.Active, { ...pageOptions(this.context), retainContextWhenHidden: true }))
  }

  attach(panel: vscode.WebviewPanel) {
    if (this.panel) this.panel.dispose()
    this.panel = panel
    this.sent = ''
    this.isDirty = true
    panel.onDidDispose(() => {
      if (this.panel !== panel) return
      this.panel = null
      this.root = null
      this.read = null
      this.detail = null
      this.view = VIEW
      this.unwatch()
    })
    panel.onDidChangeViewState(() => { if (panel.visible && this.isDirty) this.reload.ask(0) })
    panel.webview.onDidReceiveMessage((m: unknown) => {
      const said = parseGraphMessage(m)
      if (said) void this.answer(said).catch((err: unknown) => this.say({ level: 'error', title: 'The graph could not be read', text: err instanceof Error ? err.message : String(err) }))
    })
    setPage(this.context, panel, 'graph')
  }

  private async pick(wanted?: string): Promise<string | null> {
    for (const f of [...(wanted ? [wanted] : []), ...foldersByUse()]) {
      const top = await topLevel(runGit, f)
      if (top) return top
    }
    return null
  }
  private setRoot(root: string) {
    this.root = root
    this.view = { ...this.view, branch: '', limit: VIEW.limit }
    this.read = null
    this.detail = null
    this.isDirty = true
    void this.load()
  }

  private post(m: ToGraph) { void this.panel?.webview.postMessage(m) }
  private say(said: Said) { this.post({ type: 'said', said }) }

  private async answer(m: FromGraph) {
    if (m.type === 'ready') {
      this.view = m.view
      this.sent = ''
      if (!this.root) {
        // A tab restored after a reload names the repository it showed: taken only if this window still has it.
        const tops = await Promise.all(folders().map(f => topLevel(runGit, f)))
        this.root = m.root && tops.includes(m.root) ? m.root : await this.pick()
      }
      return this.load(true)
    }
    if (m.type === 'view') { this.view = m.view; return this.load(true) }
    if (m.type === 'refresh') { this.sent = ''; return this.load(true) }
    if (m.type === 'run') return this.run(m)
    const read = this.read
    if (!read) return
    if (m.type === 'detail') {
      const detail = await readDetail(runGit, read.repo, m.hash, m.against)
      if (!detail) return
      this.detail = detail
      return this.post({ type: 'detail', detail: detail.detail })
    }
    if (m.type === 'file') {
      const isKept = this.detail?.detail.hash === m.hash && (this.detail.detail.against ?? null) === m.against
      const d = isKept ? this.detail : await readDetail(runGit, read.repo, m.hash, m.against)
      const path = d?.paths[m.index]
      if (!d || path === undefined) return
      const name = d.detail.against ? `${d.detail.against.slice(0, 7)} ↔ ${m.hash.slice(0, 7)}` : m.hash.slice(0, 7)
      return this.diff(this.at(read.repo.root, d.base, path), this.at(read.repo.root, m.hash, path), `${basename(path)} (${name})`)
    }
    // A file of the working tree.
    const change = read.repo.changes[m.index]
    const path = read.changePaths[m.index]
    if (!change || path === undefined || change.path !== m.path) return
    const file = vscode.Uri.file(join(read.repo.root, path))
    const now = (() => { try { return statSync(file.fsPath) } catch { return null } })()
    if (now?.isDirectory()) return void (await vscode.commands.executeCommand('revealInExplorer', file))
    if (change.code.includes('?')) return void (await vscode.commands.executeCommand('vscode.open', file))
    return this.diff(this.at(read.repo.root, read.repo.head ?? '', path), now ? file : this.at(read.repo.root, '', path), `${basename(path)} (working tree)`)
  }

  private async run(m: Extract<FromGraph, { type: 'run' }>) {
    const root = this.root
    if (!root || this.isBusy) return
    this.isBusy = true
    this.post({ type: 'busy', isBusy: true })
    let said: Said
    try {
      said = await runAction(runGit, root, this.view, m.ask, s => this.say(s))
    } catch (err) {
      said = { level: 'error', title: 'The action could not be run', text: err instanceof Error ? err.message : String(err) }
    } finally {
      this.isBusy = false
      this.post({ type: 'busy', isBusy: false })
    }
    await this.load(true).catch(() => undefined)
    this.say(said)
  }

  /** Reads the repository again; not while nobody can see it, unless the page itself asked. */
  private async load(isAsked = false) {
    this.isDirty = true
    const panel = this.panel
    if (!panel || this.isBusy || (!isAsked && !panel.visible)) return
    if (this.isReading) return this.reload.ask(150)
    const root = this.root
    if (!root) return this.post({ type: 'none', text: NO_REPO })
    this.isReading = true
    this.isDirty = false
    try {
      const view = this.view
      const read = await readRepo(runGit, root, view)
      if (this.panel !== panel || this.root !== root) return
      if (!read) { this.sent = ''; return this.post({ type: 'none', text: NO_REPO }) }
      this.read = read
      this.served.add(root)
      await this.watch(root)
      panel.title = (vscode.workspace.workspaceFolders?.length ?? 0) > 1 ? `Git graph: ${basename(root)}` : 'Git graph'
      const text = JSON.stringify([read.repo, view])
      // Nothing changed: the page is left alone.
      if (text === this.sent) return
      this.sent = text
      this.post({ type: 'repo', repo: read.repo, view })
    } catch (err) {
      this.isDirty = true
      this.say({ level: 'error', title: 'The repository could not be read', text: err instanceof Error ? err.message : String(err) })
    } finally {
      this.isReading = false
    }
  }

  // ── Watching ───────────────────────────────────────────────────────────────────────────────

  private unwatch() {
    for (const d of this.watching) d.dispose()
    this.watching = []
    this.watchedRoot = null
  }
  private async watch(root: string) {
    if (this.watchedRoot === root) return
    this.unwatch()
    this.watchedRoot = root
    // Where this is a worktree, its own HEAD and index are under the common folder too.
    const common = await commonDir(runGit, root)
    if (this.watchedRoot !== root) return
    if (common) {
      const onGit = (rel: string | null) => { if (rel === null || isGraphFile(rel)) this.changed(250) }
      let native: FSWatcher | null = null
      try {
        native = watch(common, { recursive: true }, (_event, name) => onGit(name === null ? null : String(name)))
        native.on('error', () => native?.close())
      } catch {
        // The editor's own watcher below still sees most of it.
      }
      this.watching.push({ dispose: () => native?.close() })
      this.listen(new vscode.RelativePattern(vscode.Uri.file(common), '{HEAD,index,packed-refs,refs/**,worktrees/**,*_HEAD}'), path => onGit(relative(common, path)))
    }
    // An edited file changes the uncommitted row; a busy build must not have the graph read all the time.
    this.listen(new vscode.RelativePattern(vscode.Uri.file(root), '**/*'), path => {
      if (!/(^|\/)(\.git|node_modules)(\/|$)/.test(relative(root, path))) this.changed(1500)
    })
  }
  private listen(pattern: vscode.RelativePattern, onPath: (path: string) => void) {
    const w = vscode.workspace.createFileSystemWatcher(pattern)
    const on = (uri: vscode.Uri) => onPath(uri.fsPath)
    this.watching.push(w, w.onDidChange(on), w.onDidCreate(on), w.onDidDelete(on))
  }
  private changed(ms: number) {
    this.isDirty = true
    if (this.panel?.visible) this.reload.ask(ms)
  }

  // ── Files as they were ─────────────────────────────────────────────────────────────────────

  private at(root: string, rev: string, path: string) {
    return vscode.Uri.from({ scheme: SCHEME, path: `/${path}`, query: JSON.stringify({ root, rev }) })
  }
  private async diff(before: vscode.Uri, after: vscode.Uri, title: string) {
    await vscode.commands.executeCommand('vscode.diff', before, after, title, { preview: true })
  }
  async provideTextDocumentContent(uri: vscode.Uri): Promise<string> {
    let asked: { root?: unknown; rev?: unknown }
    try { asked = JSON.parse(uri.query) as typeof asked } catch { return '' }
    if (typeof asked.root !== 'string' || typeof asked.rev !== 'string' || !this.served.has(asked.root)) return ''
    return fileAt(runGit, asked.root, asked.rev, uri.path.slice(1))
  }
}
