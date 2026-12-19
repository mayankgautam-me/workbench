// The status bar: the session's figures at the right, a button for each tab at the left.

import * as vscode from 'vscode'

import { runGit, topLevel } from '../core/git.ts'
import { lastLimits, pickSession } from '../core/sessions.ts'
import type { SessionStore } from '../core/sessions.ts'
import { statusItems } from '../core/status.ts'
import type { ItemId } from '../core/status.ts'
import { folders } from './common.ts'
import { hasPlan } from './mapTab.ts'

const NAMES: readonly (readonly [ItemId, string])[] = [
  ['session', 'Claude: Session Colour'],
  ['agents', 'Claude: Agents and Tasks'],
  ['context', 'Claude: Context'],
  ['fiveHour', 'Claude: 5-Hour Limit'],
  ['week', 'Claude: Weekly Limit'],
  ['cost', 'Claude: Session Cost'],
]

export class StatusBar implements vscode.Disposable {
  private readonly items = new Map<ItemId, { item: vscode.StatusBarItem; shown: string }>()
  private readonly graph: vscode.StatusBarItem
  private readonly map: vscode.StatusBarItem
  // A folder found to be in a repository stays so; the others are asked again now and then.
  private readonly repos = new Set<string>()

  constructor(private readonly store: SessionStore) {
    NAMES.forEach(([id, name], i) => {
      const item = vscode.window.createStatusBarItem(`workbenchPanels.${id}`, vscode.StatusBarAlignment.Right, 1000 - i)
      item.name = name
      this.items.set(id, { item, shown: '' })
    })
    const button = (id: string, name: string, text: string, command: string, tooltip: string, priority: number) => {
      // The branch sits at 10000: these come straight after it.
      const item = vscode.window.createStatusBarItem(`workbenchPanels.${id}`, vscode.StatusBarAlignment.Left, priority)
      Object.assign(item, { name, text, command, tooltip })
      return item
    }
    this.graph = button('graph', 'Claude: Git Graph', '$(git-branch) Graph', 'workbenchPanels.openGraph', 'Open the git graph', 9999)
    this.map = button('map', 'Claude: Project Map', '$(project) Map', 'workbenchPanels.openMap', 'Open the project map', 9998)
  }

  dispose() {
    for (const { item } of this.items.values()) item.dispose()
    this.graph.dispose()
    this.map.dispose()
  }

  update(now = Date.now()) {
    const bands = this.store.bands()
    const items = statusItems(pickSession(bands, folders(), now, this.store.firstSeen), lastLimits(bands, now), now)
    for (const [id, kept] of this.items) {
      const next = items.find(i => i.id === id)
      const shown = next ? JSON.stringify(next) : ''
      if (shown === kept.shown) continue
      kept.shown = shown
      if (!next) { kept.item.hide(); continue }
      kept.item.text = next.text
      kept.item.color = next.color ?? undefined
      kept.item.tooltip = new vscode.MarkdownString(next.tooltip)
      kept.item.show()
    }
    if (folders().some(hasPlan)) this.map.show()
    else this.map.hide()
  }

  /** Whether any folder is in a git repository. */
  async findRepos() {
    const here = folders()
    for (const f of here) if (!this.repos.has(f) && (await topLevel(runGit, f))) this.repos.add(f)
    if (here.some(f => this.repos.has(f))) this.graph.show()
    else this.graph.hide()
  }
}
