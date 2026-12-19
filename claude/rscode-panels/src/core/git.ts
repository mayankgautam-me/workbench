// Runs git for the map, which lists the project's files with it: reading only, never through a shell.

import { execFile } from 'node:child_process'

export type Ran = { exitCode: number; stdout: string; stderr: string }
export const runGit = (cwd: string, args: readonly string[]): Promise<Ran> =>
  new Promise((resolve, reject) => {
    const env: NodeJS.ProcessEnv = { ...process.env, GIT_TERMINAL_PROMPT: '0', GIT_OPTIONAL_LOCKS: '0' }
    // Set where RSCode was started from a git hook: they would point git at another repository.
    for (const name of ['GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE', 'GIT_PREFIX', 'GIT_COMMON_DIR', 'GIT_NAMESPACE']) delete env[name]
    execFile('git', args, { cwd, env, timeout: 15000, maxBuffer: 64 * 1024 * 1024, encoding: 'utf8', windowsHide: true }, (err, stdout, stderr) => {
      if (!err) return resolve({ exitCode: 0, stdout, stderr })
      const code = (err as { code?: unknown }).code
      if (typeof code === 'number') return resolve({ exitCode: code, stdout, stderr })
      reject(err)
    })
  })
