// Claude Code opens a file outside the window's folder as text first, and shows it another way only
// when the editor refuses a binary file. RSCode does not refuse, so a screenshot Claude links to opened
// as its bytes. An image that opens as text is swapped here for its picture, in the same place.

import * as vscode from 'vscode'

import { isImage } from '../core/images.ts'

const PREVIEW_ID = 'vscode.media-preview'
const PREVIEW_VIEW = 'imagePreview.previewEditor'

export class ImageTabs implements vscode.Disposable {
  private readonly listener: vscode.Disposable
  /** Images being swapped now: opening the picture changes the tabs again. */
  private readonly busy = new Set<string>()

  constructor() {
    this.listener = vscode.window.tabGroups.onDidChangeTabs(e => { for (const tab of [...e.opened, ...e.changed]) void this.swap(tab) })
  }

  private async swap(tab: vscode.Tab) {
    const { input } = tab
    if (!(input instanceof vscode.TabInputText) || input.uri.scheme !== 'file' || !isImage(input.uri.path) || tab.isDirty) return
    const key = `${tab.group.viewColumn} ${input.uri}`
    if (this.busy.has(key) || !vscode.extensions.getExtension(PREVIEW_ID)) return
    this.busy.add(key)
    try {
      await vscode.commands.executeCommand('vscode.openWith', input.uri, PREVIEW_VIEW, { viewColumn: tab.group.viewColumn, preview: tab.isPreview, preserveFocus: !tab.isActive })
      // The editor may have replaced the text tab already; look for it afresh, as tabs are snapshots.
      const left = vscode.window.tabGroups.all.flatMap(g => g.tabs).filter(t =>
        t.group.viewColumn === tab.group.viewColumn && t.input instanceof vscode.TabInputText && t.input.uri.toString() === input.uri.toString())
      if (left.length) await vscode.window.tabGroups.close(left, true)
    } catch (err) {
      console.error('claude-panels: the image could not be shown as a picture', err)
    } finally {
      this.busy.delete(key)
    }
  }

  dispose() { this.listener.dispose() }
}
