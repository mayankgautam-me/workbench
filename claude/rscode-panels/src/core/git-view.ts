// What the graph's page chooses to see. Apart from the code that runs git, so the page can use it.

export type View = { branch: string; showRemotes: boolean; showTags: boolean; showWorktrees: boolean; limit: number }
/** Commits are read this many at a time. */
export const PAGE = 150
export const VIEW: View = { branch: '', showRemotes: true, showTags: true, showWorktrees: true, limit: PAGE }
