// Running git, reading a repository the way the git-graph mod does, and carrying out an action.
// Git is always started with a list of arguments, never through a shell.

import { execFile } from 'node:child_process'

import type { View } from './git-view.ts'
import { graph as G } from './mods.ts'
import type { Detail, FileStat, Repo, Target, Toast } from './mods.ts'

export type Ran = { exitCode: number; stdout: string; stderr: string }
export type Run = (cwd: string, args: readonly string[], opt?: { timeoutMs?: number; isAction?: boolean }) => Promise<Ran>
export const runGit: Run = (cwd, args, opt = {}) =>
  new Promise((resolve, reject) => {
    const env: NodeJS.ProcessEnv = { ...process.env, GIT_TERMINAL_PROMPT: '0' }
    for (const name of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_PREFIX', 'GIT_COMMON_DIR', 'GIT_NAMESPACE']) delete env[name]
    // Reading must not write: a refreshed index would set off the watcher that asked for the read.
    if (!opt.isAction) env.GIT_OPTIONAL_LOCKS = '0'
    // Never waiting on an editor: a merge or revert that would open one takes the default message.
    execFile('git', ['-c', 'core.editor=true', '-c', 'core.quotepath=false', ...args], { cwd, env, timeout: opt.timeoutMs ?? 15000, maxBuffer: 64 * 1024 * 1024, encoding: 'utf8', windowsHide: true }, (err, stdout, stderr) => {
      if (!err) return resolve({ exitCode: 0, stdout, stderr })
      const code = (err as { code?: unknown }).code
      if (typeof code === 'number') return resolve({ exitCode: code, stdout, stderr })
      reject((err as { killed?: boolean }).killed ? new Error('git took too long and was stopped') : err)
    })
  })

const ok = (r: Ran) => r.exitCode === 0

/** The top of the repository a folder is in; null where it is in none. */
export const topLevel = async (run: Run, dir: string): Promise<string | null> => {
  const r = await run(dir, ['rev-parse', '--show-toplevel']).catch(() => null)
  return r && ok(r) ? r.stdout.replace(/\n$/, '') || null : null
}
/** The folder that holds this repository's refs and worktrees, wherever it is. */
export const commonDir = async (run: Run, root: string): Promise<string | null> => {
  const r = await run(root, ['rev-parse', '--path-format=absolute', '--git-common-dir']).catch(() => null)
  return r && ok(r) ? r.stdout.trim() || null : null
}
/** Whether a file that changed under the git folder changes what the graph shows. */
export const isGraphFile = (rel: string) =>
  !rel.endsWith('.lock') && /^(worktrees\/[^/]+\/)?(HEAD|index|packed-refs|(MERGE|REBASE|CHERRY_PICK|REVERT)_HEAD|refs(\/.*)?|reftable(\/.*)?|worktrees(\/[^/]+)?)$/.test(rel)

/** A path as git names it, beside the same path made safe to draw. */
export type RepoRead = { repo: Repo; changePaths: string[] }

/** `git status --porcelain -z` as the lines the mod's parser reads, and each line's real path. */
export const splitStatus = (text: string) => {
  const parts = text.split('\0')
  const lines: string[] = []
  const paths: string[] = []
  for (let i = 0; i < parts.length; i++) {
    const p = parts[i] as string
    if (p.length <= 3) continue
    const path = p.slice(3)
    // A rename is followed by the name it had.
    const from = /^[RC]|^.[RC]/.test(p) ? parts[++i] : undefined
    lines.push(`${p.slice(0, 3)}${(from === undefined ? path : `${from} -> ${path}`).replace(/\n/g, ' ')}`)
    paths.push(path)
  }
  return { text: lines.join('\n'), paths }
}

/** Reads the repository for a view, as the mod's `load` does; null where `root` is no repository. */
export const readRepo = async (run: Run, root: string, v: View): Promise<RepoRead | null> => {
  const refs = await run(root, ['for-each-ref', `--format=${G.REF_FORMAT}`])
  if (!ok(refs)) return null
  const known = G.parseRefs(refs.stdout)
  // One branch alone, by its full name, and only one that is there.
  const one = v.branch ? known.find(x => x.kind !== 'tag' && x.name === v.branch) : undefined
  const listed = await run(root, ['worktree', 'list', '--porcelain'])
  const worktrees = ok(listed) ? G.parseWorktrees(listed.stdout).filter(w => w.path !== root) : []
  // A worktree on a detached HEAD has commits no branch reaches: the log is asked for them by name.
  const apart = v.showWorktrees ? worktrees.filter(w => !w.branch && !w.isPrunable).map(w => w.head) : []
  const revs = one
    ? [`refs/${one.kind === 'head' ? 'heads' : 'remotes'}/${one.name}`]
    : ['--branches', ...(v.showTags ? ['--tags'] : []), ...(v.showRemotes ? ['--remotes'] : []), 'HEAD', ...apart]
  const log = ['log', `--format=${G.LOG_FORMAT}`, '--no-show-signature', '--date-order', '-n', String(v.limit + 1)]
  const [found, head, branch, status, remotes, stashed, ...extras] = await Promise.all([
    run(root, [...log, ...revs, '--']),
    run(root, ['rev-parse', 'HEAD']),
    run(root, ['symbolic-ref', '-q', '--short', 'HEAD']),
    run(root, ['status', '--porcelain', '-z']),
    run(root, ['remote']),
    run(root, ['stash', 'list', `--format=${G.STASH_FORMAT}`]),
    ...G.EXTRA_QUERIES.map(q => run(root, q)),
  ])
  // A repository with no commit yet has no log: an empty graph, not an error.
  const commits = ok(found) ? G.parseLog(found.stdout) : []
  const changes = splitStatus(ok(status) ? status.stdout : '')
  return {
    changePaths: changes.paths,
    repo: {
      root,
      head: ok(head) ? head.stdout.trim() : null,
      branch: ok(branch) ? branch.stdout.trim() || null : null,
      commits: G.withStashes(commits.slice(0, v.limit), ok(stashed) ? G.parseStashes(stashed.stdout) : []),
      refs: known,
      changes: G.parseStatus(changes.text),
      remotes: ok(remotes) ? remotes.stdout.split('\n').filter(Boolean) : [],
      worktrees,
      hasMore: commits.length > v.limit,
      ...G.parseExtras(extras),
    },
  }
}

/** A commit's message and files, with what its file rows need to open a diff: each real path and the side before it ('' for none). */
export type DetailRead = { detail: Detail; paths: string[]; base: string }

export const readDetail = async (run: Run, repo: Repo, hash: string, against: string | null): Promise<DetailRead | null> => {
  const commit = repo.commits.find(c => c.hash === hash)
  if (!commit) return null
  const other = against && against !== hash && repo.commits.some(c => c.hash === against) ? against : null
  // A stash, like a merge, is shown as its difference from its first parent.
  const base = other ?? (commit.stash || commit.parents.length > 0 ? `${hash}^1` : '')
  const [body, stat] = await Promise.all([
    run(repo.root, ['log', '-1', '--no-show-signature', '--format=%B', hash]),
    run(repo.root, base ? ['diff', '--no-ext-diff', '--no-renames', '--numstat', '-z', base, hash] : ['diff-tree', '--no-commit-id', '--no-renames', '--numstat', '-z', '-r', '--root', hash]),
  ])
  const records = ok(stat) ? stat.stdout.split('\0').filter(Boolean) : []
  const files: FileStat[] = []
  const paths: string[] = []
  for (const r of records) {
    const path = r.split('\t').slice(2).join('\t')
    const file = G.parseNumstat(r.replace(/\n/g, ' '))[0]
    if (!path || !file) continue
    files.push(file)
    paths.push(path)
  }
  return { detail: { hash, body: ok(body) ? G.plain(body.stdout).trim() : '', files, against: other }, paths, base }
}

/** A file as it was at a commit; '' where it was not there. */
export const fileAt = async (run: Run, root: string, rev: string, path: string): Promise<string> => {
  if (!/^([0-9a-f]{7,64}(\^1)?|HEAD)$/.test(rev) || !path) return ''
  const entry = await run(root, ['--literal-pathspecs', 'ls-tree', '-z', rev, '--', path])
  const found = /^(\d+) (\w+) ([0-9a-f]+)\t/.exec(entry.stdout)
  if (!ok(entry) || !found) return ''
  if (found[2] === 'commit') return `Subproject commit ${found[3]}\n`
  if (found[2] !== 'blob') return ''
  const shown = await run(root, ['show', `${rev}:${path}`])
  if (!ok(shown)) throw new Error(G.explain(shown.stderr) || 'git could not read the file')
  return shown.stdout.includes('\0') ? '(a binary file)\n' : shown.stdout
}

// ── Actions ──────────────────────────────────────────────────────────────────────────────────

/**
 * What the page asks for: an action by its id, on a target, with the name typed where one is
 * needed. `at` is the commit the page showed the target on and `shown` the words it asked to
 * confirm: neither is ever run, they only have to agree with what the host works out itself.
 */
export type ActionAsk = { id: string; target: Target; input: string; at: string | null; shown: string }
export type Resolved = { label: string; commands: string[][] }

/** The commit a target stands on; undefined where the repository has no such target. */
export const standsOn = (repo: Repo, t: Target): string | null | undefined => {
  if (t.kind === 'commit') return repo.commits.find(c => c.hash === t.hash && !c.stash)?.hash
  if (t.kind === 'stash') return repo.commits.find(c => c.stash === t.name)?.hash
  if (t.kind === 'changes') return repo.changes.length > 0 ? null : undefined
  if (t.kind === 'operation') return repo.operation ? null : undefined
  if (t.kind === 'repo') return null
  return repo.refs.find(r => r.kind === t.kind && r.name === t.name)?.hash
}

/** The commands an action stands for in this repository, or why there are none to run. */
export const resolveAction = (repo: Repo, ask: ActionAsk): Resolved | { refused: string } => {
  const at = standsOn(repo, ask.target)
  if (at === undefined) return { refused: 'It is no longer in the repository.' }
  if (at !== ask.at) return { refused: 'It has moved since it was shown. Look again, then run it.' }
  const action = G.actionsFor(ask.target, repo).find(a => a.id === ask.id)
  if (!action) return { refused: 'The repository offers no such action as it stands.' }
  if (action.asks ? !G.isRefName(ask.input) : ask.input !== '') return { refused: action.asks ? `"${G.plain(ask.input)}" is not a name git accepts.` : 'This action takes no name.' }
  const commands = action.commands(ask.input)
  if (G.commandLine(commands) !== ask.shown) return { refused: 'The repository has changed, and the command would now be another one. Look again, then run it.' }
  return { label: action.label.replace(/…$/, ''), commands }
}

export type Said = Pick<Toast, 'level' | 'title' | 'text'>

/**
 * Runs an action against the repository as it is right now, stopping at the first command that
 * fails, and says what happened in the mod's words. Nothing is run where the request does not hold.
 */
export const runAction = async (run: Run, root: string, v: View, ask: ActionAsk, say: (s: Said) => void = () => undefined): Promise<Said> => {
  const before = await readRepo(run, root, v)
  if (!before) return { level: 'error', title: 'Nothing was run', text: 'This is no longer a git repository.' }
  const what = resolveAction(before.repo, ask)
  if ('refused' in what) return { level: 'warn', title: 'Nothing was run', text: what.refused }
  const { label, commands } = what
  say({ level: 'info', title: `${label}: running`, text: G.commandLine(commands) })
  let failed: { args: string[]; why: string } | null = null
  try {
    for (const args of commands) {
      const ran = await run(root, args, { timeoutMs: 120000, isAction: true })
      if (!ok(ran)) {
        failed = { args, why: G.explain(ran.stderr, ran.stdout) || `git ended with exit code ${ran.exitCode}.` }
        break
      }
    }
  } catch (err) {
    return { level: 'error', title: `${label}: git could not be run`, text: err instanceof Error ? err.message : String(err) }
  }
  if (!failed) return { level: 'ok', title: `${label}: done`, text: G.commandLine(commands) }
  const now = (await readRepo(run, root, v).catch(() => null))?.repo
  if (now?.operation && !before.repo.operation)
    return { level: 'warn', title: `${label} stopped: the ${now.operation} needs you`, text: `${failed.why} Resolve it in the files, then continue or abort the ${now.operation} from the top of the graph.` }
  if (G.isRefusal(failed.why)) return { level: 'warn', title: `${label}: git refused, nothing was changed`, text: failed.why }
  return { level: 'error', title: `${label} failed`, text: `${failed.why} (git ${failed.args.join(' ')})` }
}
