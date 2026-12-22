// Claude Code puts its ✳ button (open the last session) at the right of every tab bar, and RSCode
// cannot hide a toolbar button by right-click. Sessions open from the status bar instead, so the
// button is dropped from Claude Code's manifest; an update brings it back, and the next start
// drops it again. No vscode here, so it is tested directly.

import { readFileSync, writeFileSync } from 'node:fs'
import { join } from 'node:path'

export const CLAUDE_ID = 'anthropic.claude-code'
const BUTTONS = new Set(['claude-vscode.editor.openLast'])

/** The manifest without the button, or null when it has none. */
export const withoutTitleButton = (text: string): string | null => {
  const manifest = JSON.parse(text)
  const menu: { command?: string }[] | undefined = manifest?.contributes?.menus?.['editor/title']
  if (!Array.isArray(menu)) return null
  const kept = menu.filter(item => !BUTTONS.has(item.command ?? ''))
  if (kept.length === menu.length) return null
  manifest.contributes.menus['editor/title'] = kept
  return JSON.stringify(manifest, null, 2) + '\n'
}

/** Rewrites the manifest in the extension's folder; true when it changed, so a reload shows it. */
export const hideTitleButton = (extensionPath: string): boolean => {
  const file = join(extensionPath, 'package.json')
  const changed = withoutTitleButton(readFileSync(file, 'utf8'))
  if (changed === null) return false
  writeFileSync(file, changed)
  return true
}
