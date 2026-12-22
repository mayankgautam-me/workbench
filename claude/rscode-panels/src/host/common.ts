// What the host's parts share: the window's folders, a page's HTML, and running something once for a
// burst of changes.

import { randomBytes } from 'node:crypto'
import { realpathSync } from 'node:fs'
import * as vscode from 'vscode'

/** The window's folders on disk, each also by its real path where that is another one: a session may name either. */
export const folders = (): string[] => {
  const found = new Set<string>()
  for (const f of vscode.workspace.workspaceFolders ?? []) {
    if (f.uri.scheme !== 'file') continue
    found.add(f.uri.fsPath)
    try { found.add(realpathSync(f.uri.fsPath)) } catch { /* the folder is gone */ }
  }
  return [...found]
}

/** The window's folders, the one of the file being edited first. */
export const foldersByUse = (): string[] => {
  const uri = vscode.window.activeTextEditor?.document.uri
  const active = uri?.scheme === 'file' ? vscode.workspace.getWorkspaceFolder(uri)?.uri.fsPath : undefined
  const all = (vscode.workspace.workspaceFolders ?? []).filter(f => f.uri.scheme === 'file').map(f => f.uri.fsPath)
  return active ? [active, ...all.filter(f => f !== active)] : all
}

export const pageOptions = (context: vscode.ExtensionContext) => ({
  enableScripts: true,
  localResourceRoots: [vscode.Uri.joinPath(context.extensionUri, 'dist')],
})

/** A page of one script and one stylesheet, both from the extension; nothing else may load or run. */
export const setPage = (context: vscode.ExtensionContext, panel: vscode.WebviewPanel, name: 'map' | 'projects') => {
  const nonce = randomBytes(18).toString('base64url')
  const at = (file: string) => panel.webview.asWebviewUri(vscode.Uri.joinPath(context.extensionUri, 'dist', file)).toString()
  panel.iconPath = vscode.Uri.joinPath(context.extensionUri, 'media', `${name}.svg`)
  panel.webview.options = pageOptions(context)
  panel.webview.html = `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src ${panel.webview.cspSource}; script-src 'nonce-${nonce}';">
<meta name="viewport" content="width=device-width, initial-scale=1">
<link rel="stylesheet" href="${at('page.css')}">
</head>
<body class="${name}-page ${name}">
<div id="app"></div>
<script nonce="${nonce}" src="${at(`${name}.js`)}"></script>
</body>
</html>`
}

/** Runs `work` once, `ms` after the first of a burst of calls. */
export const soon = (work: () => void) => {
  let timer: ReturnType<typeof setTimeout> | null = null
  return {
    ask: (ms: number) => { timer ??= setTimeout(() => { timer = null; work() }, ms) },
    dispose: () => { if (timer) clearTimeout(timer); timer = null },
  }
}
