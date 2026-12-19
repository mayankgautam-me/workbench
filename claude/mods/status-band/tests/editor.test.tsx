import { expect, mock, test } from 'claude-code/testing'

const PROPS = { hasSurvey: false, isWorking: false, maxRows: 10, bodyColumns: 56 } as never

test("in an editor with its own panels the figures go to the editor and leave Claude's panel", async ($, on) => {
  on('ui.render', async () => ({ type: 'Text', props: {}, children: [''] }) as never)
  mock.store(on)
  const clock = mock.clock(on, { now: 1_000_000 })
  on('session.usage', async () => ({ value: { startedAt: 0, context: { window: 200_000, tokens: 20_000, percent: 10 }, rateLimits: [], cost: { usd: 0.1 } } }) as never)
  on('session.start', async (_$, e) => e as never)
  on('session.root', async () => ({ value: '/p' }) as never)
  on('session.id', async () => ({ value: 's1' }) as never)
  on('session.surfaces', async () => ({ value: ['vscode'] }) as never)
  on('command.register', async () => ({ value: {} }) as never)
  on('agent.list', async () => ({ value: [] }) as never)
  on('env.get', async () => ({ value: '/h' }) as never)
  let isThere = false
  const announced = 1_000_000
  on('fs.read', async () => {
    if (!isThere) throw new Error('ENOENT')
    return { value: `{"v":1,"at":${announced}}` } as never
  })
  const written: { path: string; text: string }[] = []
  on('fs.write', async (_$, e) => {
    const { path, text } = e as unknown as { path: string; text: string }
    written.push({ path, text })
    return { value: undefined } as never
  })
  await $.session.start({ source: 'startup', cwd: '/p' } as never)
  const drawnOn = async (surface: 'vscode' | 'desktop') => {
    const ui = await $.ui.mount({ plugin: 'status-band', surface, component: 'AbovePrompt', props: PROPS })
    const drawn = JSON.stringify(await ui.drawn())
    await ui.unmount()
    return drawn
  }

  // Without the extension the band is drawn and nothing is written.
  await clock.advance(2_000)
  await clock.settle()
  expect(await drawnOn('vscode')).toContain('10%')
  expect(written.length).toBe(0)

  isThere = true
  await clock.advance(2_000)
  await clock.settle()
  expect(await drawnOn('vscode')).not.toContain('10%')
  expect(await drawnOn('desktop')).toContain('10%')
  expect(written.length).toBe(1)
  expect(written[0]!.path).toBe('/h/.cache/workbench/rscode/s1.band.json')
  const shared = JSON.parse(written[0]!.text)
  expect(shared.root).toBe('/p')
  expect(shared.usage.pct).toBe(10)

  // The same figures are written again only so that the session can be seen to live.
  await clock.advance(4_000)
  await clock.settle()
  expect(written.length).toBe(1)
  await clock.advance(14_000)
  await clock.settle()
  expect(written.length).toBe(2)

  // The extension gone, its last word grows old and the band is back.
  await clock.advance(90_000)
  await clock.settle()
  expect(await drawnOn('vscode')).toContain('10%')
})
