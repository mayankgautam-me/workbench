// The project map's tab: PLAN.md's components and the files they claim, with what the live
// session is doing on them. The page draws it; the host only reads.

import { readFileSync, statSync } from 'node:fs'
import { basename, join } from 'node:path'
import * as vscode from 'vscode'

import { runGit } from '../core/git.ts'
import { parseMapMessage } from '../core/messages.ts'
import type { ToMap } from '../core/messages.ts'
import { map as M } from '../core/mods.ts'
import { buildMap, headingLine } from '../core/plan.ts'
import { pickSession } from '../core/sessions.ts'
import type { SessionStore } from '../core/sessions.ts'
import { folders, foldersByUse, pageOptions, setPage, soon } from './common.ts'

export const MAP_TYPE = 'workbenchPanels.map'
const NO_PLAN = 'No PLAN.md with components in this folder, so there is no map to show. In Claude, /map init writes one.'

const readPlan = (root: string) => {
  try { return readFileSync(join(root, 'PLAN.md'), 'utf8') } catch { return '' }
}
/** Whether a folder's PLAN.md has a component to draw; read again only when the file has changed. */
const plans = new Map<string, { stamp: string; has: boolean }>()
export const hasPlan = (root: string) => {
  let stamp = ''
  try { const s = statSync(join(root, 'PLAN.md')); stamp = `${s.mtimeMs}:${s.size}` } catch { return false }
  const known = plans.get(root)
  if (known?.stamp === stamp) return known.has
  const has = M.parsePlan(readPlan(root)).length > 0
  plans.set(root, { stamp, has })
  return has
}

export class MapTab implements vscode.Disposable {
  private panel: vscode.WebviewPanel | null = null
  private root: string | null = null
  private files: string[] | null = null
  private areFilesStale = true
  private sent = ''
  private watching: vscode.Disposable[] = []
  private readonly reload = soon(() => void this.load())

  constructor(private readonly context: vscode.ExtensionContext, private readonly store: SessionStore) {}

  dispose() {
    this.panel?.dispose()
    this.unwatch()
    this.reload.dispose()
  }

  open(folder?: string) {
    const root = (folder && hasPlan(folder) ? folder : undefined) ?? foldersByUse().find(hasPlan)
    if (!root) return void vscode.window.showInformationMessage(NO_PLAN)
    if (this.panel) {
      this.panel.reveal()
      if (folder && root !== this.root) this.setRoot(root)
      return
    }
    this.setRoot(root)
    this.attach(vscode.window.createWebviewPanel(MAP_TYPE, 'Project map', vscode.ViewColumn.Active, { ...pageOptions(this.context), retainContextWhenHidden: true }))
  }

  attach(panel: vscode.WebviewPanel) {
    if (this.panel) this.panel.dispose()
    this.panel = panel
    this.sent = ''
    panel.onDidDispose(() => {
      if (this.panel !== panel) return
      this.panel = null
      this.root = null
      this.unwatch()
    })
    panel.onDidChangeViewState(() => { if (panel.visible) this.reload.ask(0) })
    panel.webview.onDidReceiveMessage((raw: unknown) => {
      const m = parseMapMessage(raw)
      if (m?.type === 'ready') {
        this.sent = ''
        if (!this.root) {
          const root = folders().includes(m.root) ? m.root : foldersByUse().find(hasPlan) ?? foldersByUse()[0]
          if (root) this.setRoot(root)
        }
        void this.load()
      } else if (m?.type === 'openPlan') void this.openPlan(m.id)
    })
    setPage(this.context, panel, 'map')
  }

  /** The session's files changed, or five seconds went by: the page hears of it only if the map would differ. */
  update() { if (this.panel?.visible) void this.load() }

  private setRoot(root: string) {
    this.unwatch()
    this.root = root
    this.files = null
    this.areFilesStale = true
    const plan = vscode.workspace.createFileSystemWatcher(new vscode.RelativePattern(vscode.Uri.file(root), 'PLAN.md'))
    const onPlan = () => this.reload.ask(100)
    const all = vscode.workspace.createFileSystemWatcher(new vscode.RelativePattern(vscode.Uri.file(root), '**/*'), false, true, false)
    const onFile = (uri: vscode.Uri) => {
      if (/\/(\.git|node_modules)\//.test(uri.fsPath)) return
      this.areFilesStale = true
      this.reload.ask(1000)
    }
    this.watching = [plan, plan.onDidChange(onPlan), plan.onDidCreate(onPlan), plan.onDidDelete(onPlan), all, all.onDidCreate(onFile), all.onDidDelete(onFile)]
    if (this.panel) void this.load()
  }
  private unwatch() {
    for (const d of this.watching) d.dispose()
    this.watching = []
  }

  private async load() {
    const panel = this.panel
    const root = this.root
    if (!panel || !panel.visible) return
    if (!root) return this.post({ type: 'none', text: NO_PLAN })
    if (this.areFilesStale) {
      this.areFilesStale = false
      const listed = await runGit(root, ['ls-files', '-co', '--exclude-standard', '-z']).catch(() => null)
      if (this.panel !== panel || this.root !== root) return
      this.files = listed?.exitCode === 0 ? listed.stdout.split('\0').filter(Boolean) : null
    }
    const session = pickSession(this.store.maps(), folders(), Date.now(), this.store.firstSeen)
    const { areas, stats, agents } = buildMap(readPlan(root), this.files, session?.stats ?? {}, session?.agents ?? [])
    panel.title = (vscode.workspace.workspaceFolders?.length ?? 0) > 1 ? `Project map: ${basename(root)}` : 'Project map'
    this.post(areas.length === 0 ? { type: 'none', text: NO_PLAN } : { type: 'map', root, areas, stats, agents, tasks: session?.tasks ?? [] })
  }
  private post(m: ToMap) {
    const text = JSON.stringify(m)
    if (text === this.sent) return
    this.sent = text
    void this.panel?.webview.postMessage(m)
  }

  private async openPlan(id: string) {
    if (!this.root) return
    const doc = await vscode.workspace.openTextDocument(vscode.Uri.file(join(this.root, 'PLAN.md')))
    const at = new vscode.Position(headingLine(doc.getText(), id), 0)
    const editor = await vscode.window.showTextDocument(doc, { preview: false, selection: new vscode.Range(at, at) })
    editor.revealRange(new vscode.Range(at, at), vscode.TextEditorRevealType.AtTop)
  }
}
