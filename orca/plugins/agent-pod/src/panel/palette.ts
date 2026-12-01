// Colours for the scene. Night (dark Orca theme) is a moonlit sea in Tokyo Night colours; day
// (light theme) is the same sea under a pale sky, with Tokyo Night Day text colours.

export type Palette = {
  night: boolean
  skyTop: string
  skyBottom: string
  water: [string, string, string, string]
  ray: string
  snow: string
  sandTop: string
  sandBottom: string
  sandEdge: string
  rock: string
  kelpBack: string
  kelpFront: string
  fog: [number, number, number]
  caustic: string
  text: string
  textDim: string
  hudText: string
  hudDim: string
  working: string
  needs: string
  done: string
  failed: string
  pods: string[]
  tools: Record<string, string>
}

const NIGHT: Palette = {
  night: true,
  skyTop: '#0b0c14',
  skyBottom: '#1b1e2e',
  water: ['#1f3152', '#152340', '#0e172c', '#0a101e'],
  ray: 'rgba(125, 207, 255, 0.055)',
  snow: 'rgba(192, 202, 245, 0.35)',
  sandTop: '#2a2c3d',
  sandBottom: '#181a26',
  sandEdge: 'rgba(169, 177, 214, 0.18)',
  rock: '#141622',
  kelpBack: '#1a2e2c',
  kelpFront: '#234036',
  fog: [14, 23, 44],
  caustic: 'rgba(125, 207, 255, 0.06)',
  text: '#c0caf5',
  textDim: '#7982a9',
  hudText: '#c0caf5',
  hudDim: '#565f89',
  working: '#7aa2f7',
  needs: '#e0af68',
  done: '#9ece6a',
  failed: '#f7768e',
  pods: ['#7dcfff', '#bb9af7', '#73daca', '#ff9e64', '#7aa2f7', '#f7768e', '#9ece6a', '#e0af68'],
  tools: {
    read: '#7dcfff',
    edit: '#9ece6a',
    shell: '#ff9e64',
    search: '#bb9af7',
    web: '#7aa2f7',
    agent: '#f7768e',
    other: '#a9b1d6'
  }
}

const DAY: Palette = {
  night: false,
  skyTop: '#b9d3ee',
  skyBottom: '#e6eef8',
  water: ['#3f86bd', '#2a6797', '#1b4a72', '#123553'],
  ray: 'rgba(255, 255, 255, 0.08)',
  snow: 'rgba(230, 240, 255, 0.45)',
  sandTop: '#b9a77f',
  sandBottom: '#8a7a58',
  sandEdge: 'rgba(255, 245, 220, 0.35)',
  rock: '#5d5644',
  kelpBack: '#24513f',
  kelpFront: '#2f6a4c',
  fog: [27, 74, 114],
  caustic: 'rgba(255, 255, 255, 0.10)',
  text: '#e9eefc',
  textDim: '#b4c3e0',
  hudText: '#3760bf',
  hudDim: '#6172b0',
  working: '#9fc1ff',
  needs: '#ffd27a',
  done: '#b9e08a',
  failed: '#ff8fa8',
  pods: ['#a6e3ff', '#d4bfff', '#9ff0de', '#ffc39a', '#b8cdff', '#ffadbf', '#c6eb9f', '#ffe0a3'],
  tools: {
    read: '#a6e3ff',
    edit: '#c6eb9f',
    shell: '#ffc39a',
    search: '#d4bfff',
    web: '#b8cdff',
    agent: '#ffadbf',
    other: '#e9eefc'
  }
}

export function currentPalette(): Palette {
  return document.documentElement.classList.contains('light') ? DAY : NIGHT
}

/** Which colour family a tool belongs to. */
export function toolKind(tool: string): keyof Palette['tools'] {
  const t = tool.toLowerCase()
  if (/^(read|view|cat|open|notebookread|ls|list)/.test(t)) return 'read'
  if (/(edit|write|patch|apply|create|replace|notebookedit|multiedit)/.test(t)) return 'edit'
  if (/(bash|shell|exec|run|terminal|command)/.test(t)) return 'shell'
  if (/(grep|glob|search|find|rg)/.test(t)) return 'search'
  if (/(web|fetch|http|url|browse)/.test(t)) return 'web'
  if (/(task|agent|spawn|delegate)/.test(t)) return 'agent'
  return 'other'
}
