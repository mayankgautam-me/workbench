// Gives the Claude Code mods' git graph, project map and usage figures their own places in RSCode.

import * as vscode from 'vscode'

import { DATA_DIR, SessionStore, isOpenWanted } from './core/sessions.ts'
import { folders } from './host/common.ts'
import { GRAPH_TYPE, GraphTab } from './host/graphTab.ts'
import { MAP_TYPE, MapTab } from './host/mapTab.ts'
import { StatusBar } from './host/statusBar.ts'

export function activate(context: vscode.ExtensionContext) {
  const store = new SessionStore(DATA_DIR, () => update())
  const graph = new GraphTab(context)
  const map = new MapTab(context, store)
  const status = new StatusBar(store)
  let handledAt = 0

  const update = () => {
    status.update()
    map.update()
    const asked = store.openRequest()
    if (!asked || !isOpenWanted(asked, folders(), Date.now(), handledAt)) return
    handledAt = asked.at
    if (asked.view === 'graph') void graph.open(asked.root)
    else map.open(asked.root)
  }

  context.subscriptions.push(
    store, graph, map, status,
    vscode.commands.registerCommand('workbenchPanels.openGraph', () => graph.open()),
    vscode.commands.registerCommand('workbenchPanels.openMap', () => map.open()),
    vscode.window.registerWebviewPanelSerializer(GRAPH_TYPE, { deserializeWebviewPanel: async panel => graph.attach(panel) }),
    vscode.window.registerWebviewPanelSerializer(MAP_TYPE, { deserializeWebviewPanel: async panel => map.attach(panel) }),
    vscode.workspace.onDidChangeWorkspaceFolders(() => { update(); void status.findRepos() }),
    // A repository made since: noticed when the window is come back to.
    vscode.window.onDidChangeWindowState(s => { if (s.focused) void status.findRepos() }),
  )
  try {
    store.announce()
  } catch (err) {
    console.error('claude-panels: the data folder could not be written', err)
  }
  store.start()
  update()
  void status.findRepos()
}

export function deactivate() {}
