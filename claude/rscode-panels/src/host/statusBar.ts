// The status bar: the session's colour and figures first at the right, the map's button with Claude's
// at the left after the branch and problems, and dim separators between the groups.

import * as vscode from 'vscode'

import { lastLimits, pickSession } from '../core/sessions.ts'
import type { SessionStore } from '../core/sessions.ts'
import { PLACE, statusItems } from '../core/status.ts'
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
  private readonly map: vscode.StatusBarItem
  private readonly lines: vscode.StatusBarItem[] = []
  private readonly figureLines: vscode.StatusBarItem[]

  constructor(private readonly store: SessionStore) {
    NAMES.forEach(([id, name], i) => {
      const item = vscode.window.createStatusBarItem(`workbenchPanels.${id}`, vscode.StatusBarAlignment.Right, id === 'session' ? PLACE.session : PLACE.figures - i)
      item.name = name
      this.items.set(id, { item, shown: '' })
    })
    this.map = vscode.window.createStatusBarItem('workbenchPanels.map', vscode.StatusBarAlignment.Left, PLACE.map)
    const L = vscode.StatusBarAlignment.Left, R = vscode.StatusBarAlignment.Right
    for (const [id, side, at] of [['afterBranch', L, PLACE.afterBranch], ['afterProblems', L, PLACE.problemsAfter], ['beforeOthers', L, PLACE.beforeOthers]] as const)
      this.lines.push(this.line(id, side, at))
    this.figureLines = [this.line('afterSession', R, PLACE.afterSession), this.line('afterFigures', R, PLACE.afterFigures)]
    for (const l of this.lines) l.show()
    Object.assign(this.map, { name: 'Claude: Project Map', text: '$(project) Map', command: 'workbenchPanels.openMap', tooltip: 'Open the project map' })
  }

  /** A dim bar between two groups; right-click the status bar to hide it like any other item. */
  private line(id: string, side: vscode.StatusBarAlignment, at: number) {
    const item = vscode.window.createStatusBarItem(`workbenchPanels.line.${id}`, side, at)
    Object.assign(item, { name: 'Separator', text: '│', color: new vscode.ThemeColor('descriptionForeground') })
    return item
  }

  dispose() {
    for (const l of [...this.lines, ...this.figureLines]) l.dispose()
    for (const { item } of this.items.values()) item.dispose()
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
    // The bar after the colour only when both sides have something; the one after the figures when they show.
    const has = (id: ItemId) => items.some(i => i.id === id)
    const figures = items.some(i => i.id !== 'session')
    const [afterSession, afterFigures] = this.figureLines as [vscode.StatusBarItem, vscode.StatusBarItem]
    if (has('session') && figures) afterSession.show(); else afterSession.hide()
    if (items.length) afterFigures.show(); else afterFigures.hide()
    if (folders().some(hasPlan)) this.map.show()
    else this.map.hide()
  }
}
