// What the Projects page and the host share: the messages, and the words the page draws. No node
// and no vscode, so the page can bundle it.

export type Project = { id: string; name: string; group: string; path: string; branch: string; at: number | null }
export type FromProjects = { type: 'ready' } | { type: 'open'; id: string; newWindow: boolean } | { type: 'openFolder' } | { type: 'forget'; id: string }
export type ToProjects = { type: 'projects'; recent: Project[]; groups: { name: string; projects: Project[] }[]; home: string }

/** A path with the home folder as ~. */
export const tilde = (path: string, home: string) => (path === home || path.startsWith(home + '/') ? '~' + path.slice(home.length) : path)

/** How long ago, in the fewest words. */
export const ago = (at: number, now: number) => {
  const s = Math.max(0, Math.round((now - at) / 1000))
  if (s < 60) return 'now'
  if (s < 3600) return `${Math.floor(s / 60)}m`
  if (s < 86400) return `${Math.floor(s / 3600)}h`
  if (s < 86400 * 30) return `${Math.floor(s / 86400)}d`
  return `${Math.floor(s / (86400 * 30))}mo`
}

/** Whether every letter of the query comes in order in the text; a lower score is a closer match. */
export const match = (query: string, text: string): number | null => {
  const q = query.toLowerCase().replace(/\s+/g, '')
  if (!q) return 0
  const t = text.toLowerCase()
  const at = t.indexOf(q)
  if (at >= 0) return at
  let i = 0, gaps = 0, last = -1
  for (let j = 0; j < t.length && i < q.length; j++) {
    if (t[j] !== q[i]) continue
    if (last >= 0) gaps += j - last - 1
    last = j
    i++
  }
  return i === q.length ? 100 + gaps : null
}
