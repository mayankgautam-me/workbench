// Gives the Claude Code mods' project map and usage figures their own places in RSCode, and a
// button for a new Claude session in a tab.

import * as vscode from 'vscode'

import { DATA_DIR, SessionStore, isOpenWanted } from './core/sessions.ts'
import { folders } from './host/common.ts'
import { MAP_TYPE, MapTab } from './host/mapTab.ts'
import { StatusBar } from './host/statusBar.ts'
import { ClaudeButton } from './host/claudeButton.ts'

export function activate(context: vscode.ExtensionContext) {
  const store = new SessionStore(DATA_DIR, () => update())
  const map = new MapTab(context, store)
  const status = new StatusBar(store)
  let handledAt = 0

  const update = () => {
    status.update()
    map.update()
    const asked = store.openRequest()
    if (!asked || !isOpenWanted(asked, folders(), Date.now(), handledAt)) return
    handledAt = asked.at
    map.open(asked.root)
  }

  context.subscriptions.push(
    store, map, status, new ClaudeButton(),
    vscode.commands.registerCommand('workbenchPanels.openMap', () => map.open()),
    vscode.window.registerWebviewPanelSerializer(MAP_TYPE, { deserializeWebviewPanel: async panel => map.attach(panel) }),
    vscode.workspace.onDidChangeWorkspaceFolders(() => update()),
  )
  try {
    store.announce()
  } catch (err) {
    console.error('claude-panels: the data folder could not be written', err)
  }
  store.start()
  update()
}

export function deactivate() {}
