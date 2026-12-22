// A new Claude Code session as an editor tab, from a button in the status bar.
// Claude Code's own command does the work; without that extension the buttons say so.

import * as vscode from 'vscode'

import { PLACE } from '../core/status.ts'

export const NEW_SESSION = 'workbenchPanels.newClaudeSession'
const CLAUDE_COMMAND = 'claude-vscode.editor.open'

export const newSession = async () => {
  if ((await vscode.commands.getCommands(true)).includes(CLAUDE_COMMAND)) await vscode.commands.executeCommand(CLAUDE_COMMAND)
  else vscode.window.showInformationMessage('Claude Code is not installed or not started in this window.')
}

export class ClaudeButton implements vscode.Disposable {
  private readonly item: vscode.StatusBarItem
  private readonly command: vscode.Disposable

  constructor() {
    this.command = vscode.commands.registerCommand(NEW_SESSION, newSession)
    // After the problems, just before the project map's button.
    this.item = vscode.window.createStatusBarItem('workbenchPanels.newClaude', vscode.StatusBarAlignment.Left, PLACE.newClaude)
    Object.assign(this.item, { name: 'Claude: New Session', text: '$(add) Claude', command: NEW_SESSION, tooltip: 'Open a new Claude Code session in a tab (Cmd+Shift+Esc)' })
    this.item.show()
  }

  dispose() {
    this.item.dispose()
    this.command.dispose()
  }
}
