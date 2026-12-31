// Tints the window's title and status bar in its project's colour, through the folder's own settings.

import { homedir } from 'node:os'
import * as vscode from 'vscode'

import { DATA_DIR } from '../core/sessions.ts'
import { colourOf, coloursFile, keepOutOfGit, withTint } from '../core/windowColour.ts'

export const tintWindow = async () => {
  // A window of one folder: with several, the settings would go into the .code-workspace file.
  const open = vscode.workspace.workspaceFolders ?? []
  const root = open[0]?.uri
  if (open.length !== 1 || !root || root.scheme !== 'file' || vscode.workspace.workspaceFile) return
  if (root.fsPath === homedir() || root.fsPath === '/') return
  const workbench = vscode.workspace.getConfiguration('workbench')
  const themes = {
    dark: workbench.get<string>('preferredDarkColorTheme') ?? 'GitHub Dark Default',
    light: workbench.get<string>('preferredLightColorTheme') ?? 'GitHub Light Default',
  }
  try {
    const now = workbench.inspect('colorCustomizations')?.workspaceValue
    const next = withTint(now, colourOf(coloursFile(DATA_DIR), root.fsPath), themes)
    if (next && await keepOutOfGit(root.fsPath)) await workbench.update('colorCustomizations', next, vscode.ConfigurationTarget.Workspace)
  } catch (err) {
    console.error('claude-panels: the window could not be given its colour', err)
  }
}
