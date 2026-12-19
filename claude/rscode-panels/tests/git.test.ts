// The real reading path and the real actions, on a throwaway repository.

import { afterAll, beforeAll, expect, test } from 'bun:test'
import { execFileSync } from 'node:child_process'
import { existsSync, mkdirSync, mkdtempSync, realpathSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'

import { VIEW } from '../src/core/git-view.ts'
import { commonDir, fileAt, isGraphFile, readDetail, readRepo, resolveAction, runAction, runGit, splitStatus, standsOn, topLevel } from '../src/core/git.ts'
import type { ActionAsk, Run } from '../src/core/git.ts'
import { graph as G } from '../src/core/mods.ts'
import type { Repo, Target } from '../src/core/mods.ts'

let base = ''
let root = ''
let time = 1_700_000_000
const env = { ...process.env, GIT_CONFIG_GLOBAL: '/dev/null', GIT_CONFIG_SYSTEM: '/dev/null' }
const git = (...args: string[]) => {
  time += 60
  return execFileSync('git', ['-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false', ...args], { cwd: root, encoding: 'utf8', env: { ...env, GIT_AUTHOR_DATE: `${time} +0000`, GIT_COMMITTER_DATE: `${time} +0000` }, stdio: ['ignore', 'pipe', 'pipe'] }).trim()
}
const write = (path: string, text: string) => writeFileSync(join(root, path), text)
const commit = (path: string, text: string, message: string) => { write(path, text); git('add', '-A'); git('commit', '-m', message); return git('rev-parse', 'HEAD') }
const read = async () => (await readRepo(runGit, root, VIEW)) as NonNullable<Awaited<ReturnType<typeof readRepo>>>

/** Every command git is started with, the reads left out. */
const spy = () => {
  const ran: string[][] = []
  const run: Run = (cwd, args, opt) => { if (opt?.isAction) ran.push([...args]); return runGit(cwd, args, opt) }
  return { ran, run }
}
const askFor = (repo: Repo, target: Target, id: string, input = ''): ActionAsk => {
  const action = G.actionsFor(target, repo).find(a => a.id === id)
  return { id, target, input, at: standsOn(repo, target) ?? null, shown: action ? G.commandLine(action.commands(input)) : '' }
}

let first = '', merge = ''
beforeAll(() => {
  base = realpathSync(mkdtempSync(join(tmpdir(), 'claude-panels-')))
  root = join(base, 'repo')
  mkdirSync(root)
  git('init', '-q', '-b', 'main')
  git('config', 'user.name', 'Test')
  git('config', 'user.email', 'test@example.invalid')
  first = commit('a.txt', 'one\n', 'First\n\nWith a body <b>and markup</b>.')
  git('tag', 'v1')
  git('checkout', '-q', '-b', 'side')
  commit('side file.txt', 'side\n', 'On the side')
  git('checkout', '-q', 'main')
  commit('a.txt', 'one\ntwo\n', 'Second')
  git('merge', '--no-ff', '-m', 'Merge side', 'side')
  merge = git('rev-parse', 'HEAD')
  git('tag', '-a', '-m', 'annotated', 'v2')
  git('branch', 'stale', first)
  write('a.txt', 'put aside\n')
  git('stash', 'push', '-m', 'later')
  write('a.txt', 'changed\n')
  write('naïve new.txt', 'new\n')
  git('worktree', 'add', '-q', '--detach', join(base, 'other'), first)
})
afterAll(() => rmSync(base, { recursive: true, force: true }))

test('reads merges, tags, a stash, changes and worktrees', async () => {
  expect(await topLevel(runGit, root)).toBe(root)
  expect(await topLevel(runGit, base)).toBeNull()
  const { repo, changePaths } = await read()
  expect(repo.branch).toBe('main')
  expect(repo.head).toBe(merge)
  expect(repo.commits.filter(c => !c.stash).map(c => c.subject)).toEqual(['Merge side', 'Second', 'On the side', 'First'])
  expect(repo.commits[0]?.stash).toBe('stash@{0}')
  expect(repo.commits.find(c => c.hash === merge)?.parents).toHaveLength(2)
  expect(repo.refs.filter(r => r.kind === 'tag').map(r => [r.name, r.hash])).toEqual([['v1', first], ['v2', merge]])
  expect(repo.changes).toEqual([{ code: 'M', path: 'a.txt' }, { code: '??', path: 'naïve new.txt' }])
  expect(changePaths).toEqual(['a.txt', 'naïve new.txt'])
  expect(repo.worktrees.map(w => [w.name, w.branch])).toEqual([['other', null]])
  expect(repo.hasMore).toBe(false)
  expect(G.lanesOf(G.layout(repo.commits))).toBeGreaterThan(1)
})

test('shows one branch alone, pages, and ignores a branch that is not there', async () => {
  const side = await readRepo(runGit, root, { ...VIEW, branch: 'side' })
  expect(side?.repo.commits.map(c => c.subject)).toEqual(['On the side', 'First'])
  const paged = await readRepo(runGit, root, { ...VIEW, limit: 1 })
  expect(paged?.repo.hasMore).toBe(true)
  const option = await readRepo(runGit, root, { ...VIEW, branch: '--output=/tmp/x' })
  expect(option?.repo.commits.length).toBe(5)
})

test('a commit\'s message and files, against its parent or a marked commit', async () => {
  const { repo } = await read()
  const plain = await readDetail(runGit, repo, first, null)
  expect(plain?.detail.body).toContain('With a body <b>and markup</b>.')
  expect(plain?.detail.files).toEqual([{ added: 1, removed: 0, path: 'a.txt' }])
  expect(plain?.base).toBe('')
  const merged = await readDetail(runGit, repo, merge, null)
  expect(merged?.paths).toEqual(['side file.txt'])
  const stash = repo.commits.find(c => c.stash)?.hash ?? ''
  expect((await readDetail(runGit, repo, stash, null))?.paths).toEqual(['a.txt'])
  const against = await readDetail(runGit, repo, merge, first)
  expect(against?.detail.against).toBe(first)
  expect(against?.paths).toEqual(['a.txt', 'side file.txt'])
  expect(await readDetail(runGit, repo, 'f'.repeat(40), null)).toBeNull()
})

test('a file as it was, and nothing where it was not', async () => {
  expect(await fileAt(runGit, root, merge, 'a.txt')).toBe('one\ntwo\n')
  expect(await fileAt(runGit, root, `${merge}^1`, 'side file.txt')).toBe('')
  expect(await fileAt(runGit, root, '', 'a.txt')).toBe('')
  expect(await fileAt(runGit, root, '--output=x', 'a.txt')).toBe('')
})

test('an action that does not hold runs nothing', async () => {
  const { repo } = await read()
  const commitTarget: Target = { kind: 'commit', hash: first }
  const good = askFor(repo, commitTarget, 'tag', 'v3')
  const bad: ActionAsk[] = [
    { ...good, id: 'format-disk' },
    { ...good, input: '--force' },
    { ...good, input: 'a b' },
    { ...good, input: '' },
    { ...good, target: { kind: 'commit', hash: 'f'.repeat(40) }, at: 'f'.repeat(40) },
    { ...good, at: merge },
    { ...good, shown: 'git tag v3' },
    askFor(repo, { kind: 'head', name: 'nowhere' }, 'delete-force'),
    // The checked-out branch offers no delete.
    askFor(repo, { kind: 'head', name: 'main' }, 'delete-force'),
    { ...askFor(repo, { kind: 'stash', name: 'stash@{0}' }, 'drop'), at: first },
    { ...askFor(repo, { kind: 'stash', name: 'stash@{0}' }, 'drop'), input: 'x' },
    askFor(repo, { kind: 'operation' }, 'abort'),
  ]
  for (const ask of bad) {
    const { ran, run } = spy()
    const said = await runAction(run, root, VIEW, ask)
    expect(said.title).toBe('Nothing was run')
    expect(ran).toEqual([])
  }
  expect(git('tag')).toBe('v1\nv2')
  expect(resolveAction(repo, good)).toEqual({ label: 'Tag', commands: [['tag', 'v3', first]] })
})

test('an action that holds runs its commands and says so; a refusal is a warning', async () => {
  const { repo } = await read()
  const { ran, run } = spy()
  const said = await runAction(run, root, VIEW, askFor(repo, { kind: 'commit', hash: first }, 'branch', 'topic/one'))
  expect(said).toEqual({ level: 'ok', title: 'Branch: done', text: `git branch topic/one ${first}` })
  expect(ran).toEqual([['branch', 'topic/one', first]])
  expect(git('rev-parse', 'topic/one')).toBe(first)
  const again = await runAction(run, root, VIEW, askFor((await read()).repo, { kind: 'commit', hash: first }, 'branch', 'topic/one'))
  expect(again.level).toBe('warn')
  expect(again.title).toBe('Branch: git refused, nothing was changed')
})

test('a conflict leaves the operation to continue or abort', async () => {
  git('stash', 'push', '--include-untracked')
  git('checkout', '-q', '-b', 'clash', first)
  commit('a.txt', 'other\n', 'Clash')
  const said = await runAction(runGit, root, VIEW, askFor((await read()).repo, { kind: 'head', name: 'main' }, 'merge'))
  expect(said.title).toBe('Merge into clash stopped: the merge needs you')
  const during = (await read()).repo
  expect(during.operation).toBe('merge')
  expect((await runAction(runGit, root, VIEW, askFor(during, { kind: 'operation' }, 'abort'))).level).toBe('ok')
  expect((await read()).repo.operation).toBeNull()
})

test('reading writes nothing in the git folder, and a worktree shares the main one', async () => {
  const other = join(base, 'other')
  expect(await commonDir(runGit, other)).toBe(join(root, '.git'))
  const before = git('stash', 'list')
  await read()
  expect(git('stash', 'list')).toBe(before)
  expect(existsSync(join(root, '.git', 'index.lock'))).toBe(false)
})

test('an empty repository is an empty graph', async () => {
  const empty = join(base, 'empty')
  mkdirSync(empty)
  execFileSync('git', ['init', '-q', '-b', 'main', empty], { env })
  const got = await readRepo(runGit, empty, VIEW)
  expect(got?.repo.commits).toEqual([])
  expect(got?.repo.head).toBeNull()
  expect(await readRepo(runGit, base, VIEW)).toBeNull()
})

test('status records, with a rename and odd names', () => {
  const got = splitStatus('R  new name\0old name\0?? a\nb\0 M c\0')
  expect(got.paths).toEqual(['new name', 'a\nb', 'c'])
  expect(G.parseStatus(got.text)).toEqual([{ code: 'R', path: 'old name -> new name' }, { code: '??', path: 'a b' }, { code: 'M', path: 'c' }])
})

test('which files under the git folder matter', () => {
  for (const f of ['HEAD', 'index', 'packed-refs', 'refs/heads/main', 'refs/stash', 'MERGE_HEAD', 'worktrees/x/HEAD', 'worktrees/x/index', 'worktrees/x']) expect(isGraphFile(f)).toBe(true)
  for (const f of ['objects/ab/cd', 'index.lock', 'refs/heads/main.lock', 'COMMIT_EDITMSG', 'logs/HEAD', 'FETCH_HEAD', 'config']) expect(isGraphFile(f)).toBe(false)
})
