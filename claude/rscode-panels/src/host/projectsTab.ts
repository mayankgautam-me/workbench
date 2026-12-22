// The Projects tab: an empty window opens it, and a window with a folder adds that folder to the
// recent list it shows. The page names a project the host sent; the host opens it.

import { homedir } from 'node:os'
import * as vscode from 'vscode'

import { DATA_DIR } from '../core/sessions.ts'
import { buildProjects, cloneRoot, parseProjectsMessage, readRecent, recentFile, scanClones, withOpened, writeRecent } from '../core/projects.ts'
import type { ToProjects } from '../core/projects.ts'
import { folders, pageOptions, setPage } from './common.ts'

export const PROJECTS_TYPE = 'workbenchPanels.projects'
const FILE = recentFile(DATA_DIR)

export class ProjectsTab implements vscode.Disposable {
  private panel: vscode.WebviewPanel | null = null
  private shown = new Set<string>()

  constructor(private readonly context: vscode.ExtensionContext) {}

  dispose() { this.panel?.dispose() }

  /** This window's folders go to the top of the recent list. */
  remember() {
    const open = (vscode.workspace.workspaceFolders ?? []).filter(f => f.uri.scheme === 'file').map(f => f.uri.fsPath)
    if (!open.length) return
    try { writeRecent(FILE, withOpened(readRecent(FILE), open, Date.now())) } catch (err) { console.error('claude-panels: the recent projects could not be written', err) }
  }

  open() {
    if (this.panel) return this.panel.reveal()
    const panel = vscode.window.createWebviewPanel(PROJECTS_TYPE, 'Projects', vscode.ViewColumn.Active, { ...pageOptions(this.context), retainContextWhenHidden: true })
    this.panel = panel
    setPage(this.context, panel, 'projects')
    panel.onDidDispose(() => { if (this.panel === panel) this.panel = null })
    panel.onDidChangeViewState(() => { if (panel.visible) this.send() })
    panel.webview.onDidReceiveMessage(async (raw: unknown) => {
      const m = parseProjectsMessage(raw)
      if (!m) return
      if (m.type === 'ready') return this.send()
      if (m.type === 'openFolder') return void vscode.commands.executeCommand('workbench.action.files.openFolder')
      if (!this.shown.has(m.id)) return
      if (m.type === 'forget') {
        writeRecent(FILE, readRecent(FILE).filter(r => r.path !== m.id))
        return this.send()
      }
      // A window with no folder takes the project itself; one with a folder, or Cmd, opens another.
      const newWindow = m.newWindow || folders().length > 0
      await vscode.commands.executeCommand('vscode.openFolder', vscode.Uri.file(m.id), { forceNewWindow: newWindow })
    })
  }

  private send() {
    if (!this.panel) return
    const root = cloneRoot()
    const data: ToProjects = buildProjects(readRecent(FILE), scanClones(root), root, homedir())
    this.shown = new Set([...data.recent, ...data.groups.flatMap(g => g.projects)].map(p => p.id))
    void this.panel.webview.postMessage(data)
  }
}
