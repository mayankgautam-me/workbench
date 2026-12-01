// The pod: one whale per agent, placed by state (surface: needs you, mid-water: working,
// sand: done) and drawn toward its workspace's part of the sea, plus the bubbles, spouts and
// text they give off.
import { agentDisplayName, type PodAgent, type PodState, type PodWorkspace, type ToolCall } from '../protocol'
import { blowholeOf, drawOrca, mouthOf, type OrcaPose } from './orca-draw'
import { toolKind, type Palette } from './palette'
import { sandAt, surfaceAt, type Layout } from './scene'

type Whale = {
  key: string
  agent: PodAgent
  pose: OrcaPose
  vx: number
  vy: number
  tx: number
  ty: number
  retargetAt: number
  size: number
  seed: number
  leaving: boolean
  alpha: number
  nextSpout: number
  nextRipple: number
  nextBreath: number
  lastTool: ToolCall | null
}

type Bubble = { x: number; y: number; r: number; vy: number; wobble: number; age: number }
type Mist = { x: number; y: number; vx: number; vy: number; r: number; age: number; life: number }
type Ripple = { x: number; age: number; life: number; color: string }
type Floater = { text: string; color: string; x: number; y: number; age: number; life: number }

const NEEDS: PodState[] = ['blocked', 'waiting']
const needsYou = (s: PodState) => NEEDS.includes(s)

function hash(text: string): number {
  let h = 2166136261
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i)
    h = Math.imul(h, 16777619)
  }
  return (h >>> 0) / 4294967296
}

export function ago(ms: number, now: number): string {
  const s = Math.max(0, Math.round((now - ms) / 1000))
  if (s < 60) return `${s}s`
  const m = Math.round(s / 60)
  if (m < 60) return `${m}m`
  const h = Math.floor(m / 60)
  return h < 24 ? `${h}h ${m % 60}m` : `${Math.floor(h / 24)}d`
}

export function stateWord(state: PodState): string {
  return needsYou(state) ? 'needs you' : state
}

export class Pod {
  private whales = new Map<string, Whale>()
  private workspaces: PodWorkspace[] = []
  private bubbles: Bubble[] = []
  private mist: Mist[] = []
  private ripples: Ripple[] = []
  private floaters: Floater[] = []
  private layout: Layout | null = null
  private placedOnce = false
  private visibleKeys: Set<string> | null = null

  private visible(w: Whale): boolean { return !this.visibleKeys || this.visibleKeys.has(w.key) }
  get allAgents(): PodAgent[] { return [...this.whales.values()].filter(w => !w.leaving).map(w => w.agent) }
  get allWorkspaces(): PodWorkspace[] { return this.workspaces }
  private get visibleWorkspaces(): PodWorkspace[] {
    const ids = new Set(this.allAgents.filter(a => !this.visibleKeys || this.visibleKeys.has(a.key)).map(a => a.workspaceId))
    return this.workspaces.filter(w => ids.has(w.id))
  }
  clear(): void {
    this.whales.clear(); this.workspaces = []; this.visibleKeys = null; this.placedOnce = false
    this.bubbles = []; this.floaters = []; this.mist = []; this.ripples = []
  }
  setVisible(keys: Set<string> | null): void {
    const old = this.visibleKeys
    if (old === null && keys === null || old && keys && old.size === keys.size && [...old].every(k => keys.has(k))) return
    this.visibleKeys = keys
    this.bubbles = []; this.floaters = []; this.mist = []; this.ripples = []
    for (const w of this.whales.values()) if (!w.leaving && this.visible(w)) this.placeAtTarget(w)
  }
  showToolDetail = true

  get size(): number {
    let n = 0
    for (const w of this.whales.values()) if (!w.leaving && this.visible(w)) n++
    return n
  }

  counts(): { working: number; needs: number; done: number } {
    const c = { working: 0, needs: 0, done: 0 }
    for (const w of this.whales.values()) {
      if (w.leaving || !this.visible(w)) continue
      if (needsYou(w.agent.state)) c.needs++
      else if (w.agent.state === 'done') c.done++
      else c.working++
    }
    return c
  }

  workspaceOf(id: string): PodWorkspace | undefined {
    return this.workspaces.find((w) => w.id === id)
  }

  podColor(pal: Palette, workspaceId: string): string {
    const i = this.workspaces.findIndex((w) => w.id === workspaceId)
    return pal.pods[(i < 0 ? 0 : i) % pal.pods.length]
  }

  agent(key: string): PodAgent | undefined {
    const w = this.whales.get(key)
    return w && !w.leaving ? w.agent : undefined
  }

  /** Replaces the whole picture: new agents swim in, gone ones swim off. */
  setData(workspaces: PodWorkspace[], agents: PodAgent[]): void {
    this.workspaces = workspaces
    const seen = new Set<string>()
    for (const agent of agents) {
      seen.add(agent.key)
      const existing = this.whales.get(agent.key)
      if (existing) {
        // Existing events may have arrived while a snapshot was being assembled.
        const state = existing.agent.since > agent.since ? existing.agent.state : agent.state
        const since = Math.max(existing.agent.since, agent.since)
        const changed = existing.agent.state !== state
        const calls = new Map([...existing.agent.tools, ...agent.tools].map(t => [JSON.stringify([t.at,t.tool,t.detail]), t]))
        const tools = [...calls.values()].sort((a,b) => a.at-b.at).slice(-20)
        existing.agent = { ...agent, state, since, tools }
        existing.leaving = false
        if (changed) existing.retargetAt = 0
      } else {
        this.whales.set(agent.key, this.spawn(agent))
      }
    }
    for (const [key, whale] of this.whales) if (!seen.has(key)) this.leave(whale)
    if (this.layout && !this.placedOnce && agents.length > 0) {
      this.placedOnce = true
      for (const whale of this.whales.values()) this.placeAtTarget(whale)
    }
  }

  setState(key: string, state: PodState, since: number): boolean {
    const whale = this.whales.get(key)
    if (!whale || whale.leaving) return false
    if (since < whale.agent.since) return true
    if (whale.agent.state !== state) whale.retargetAt = 0
    whale.agent = { ...whale.agent, state, since }
    return true
  }

  /** Finds the agent a tool call belongs to and lets it blow bubbles. */
  toolCall(call: ToolCall): boolean {
    let whale = call.terminalId ? this.whales.get(call.terminalId) : undefined
    if (!whale) {
      for (const w of this.whales.values()) {
        if (w.agent.terminalId === call.terminalId && call.terminalId) whale = w
      }
    }
    if (!whale) {
      // No terminal id: the only agent of that kind in that workspace, if there is one.
      const candidates = [...this.whales.values()].filter(
        (w) => !w.leaving && w.agent.agent === call.agent && (!call.workspaceId || w.agent.workspaceId === call.workspaceId)
      )
      if (candidates.length === 1) whale = candidates[0]
    }
    if (!whale) return false
    whale.lastTool = call
    whale.agent = { ...whale.agent, tools: [...whale.agent.tools, call].slice(-20) }
    if (!this.layout || !this.visible(whale)) return true
    const mouth = mouthOf(whale.pose)
    const L = whale.pose.length
    for (let i = 0; i < 5 + Math.floor(Math.random() * 4); i++) {
      this.bubbles.push({
        x: mouth.x + (Math.random() - 0.5) * L * 0.08,
        y: mouth.y - Math.random() * L * 0.05,
        r: 1.2 + Math.random() * Math.max(1.5, L * 0.035),
        vy: -(18 + Math.random() * 26),
        wobble: Math.random() * Math.PI * 2,
        age: -i * 0.06
      })
    }
    const pal = this.lastPalette
    const text = this.showToolDetail && call.detail ? `${call.tool} ${call.detail}` : call.tool
    // Stack on any floater this whale gave off a moment ago.
    const recent = this.floaters.filter((f) => f.age < 0.6 && Math.abs(f.x - mouth.x) < L * 0.6).length
    this.floaters.push({
      text,
      color: pal ? pal.tools[toolKind(call.tool)] : '#c0caf5',
      x: mouth.x,
      y: mouth.y - L * 0.12 - recent * 13,
      age: 0,
      life: 3.4
    })
    if (this.floaters.length > 40) this.floaters.splice(0, this.floaters.length - 40)
    return true
  }

  hitTest(x: number, y: number): string | null {
    let best: string | null = null
    let bestD = Infinity
    for (const w of this.whales.values()) {
      if (w.leaving || !this.visible(w)) continue
      const L = w.pose.length
      const dx = (x - w.pose.x) / (L * 0.55)
      const dy = (y - w.pose.y) / (L * 0.2)
      const d = dx * dx + dy * dy
      if (d < 1 && d < bestD) {
        bestD = d
        best = w.key
      }
    }
    return best
  }

  private lastPalette: Palette | null = null

  resize(layout: Layout): void {
    const first = !this.layout
    this.layout = layout
    for (const w of this.whales.values()) {
      w.pose.length = this.lengthFor(w)
      w.retargetAt = 0
      if (first) this.placeAtTarget(w)
    }
    if (first && this.whales.size > 0) this.placedOnce = true
  }

  private lengthFor(w: { size: number }): number {
    const L = this.layout
    if (!L) return 80
    const crowd = this.size > 6 ? 0.82 : this.size > 3 ? 0.92 : 1
    const base = Math.min(L.width * 0.24, (L.seabed - L.surface) * 0.26)
    return Math.max(38, Math.min(120, base)) * crowd * w.size
  }

  private spawn(agent: PodAgent): Whale {
    const seed = hash(agent.key)
    const size = 0.9 + seed * 0.2
    const L = this.layout
    const fromLeft = hash(agent.key + 'side') < 0.5
    const whale: Whale = {
      key: agent.key,
      agent,
      pose: {
        x: L ? (fromLeft ? -60 : L.width + 60) : 0,
        y: L ? (L.surface + L.seabed) / 2 : 0,
        length: 80,
        facing: fromLeft ? 1 : -1,
        pitch: 0,
        phase: seed * 10,
        beat: 0.6,
        fin: hash(agent.key + 'fin') < 0.5 ? 1 : 0.15,
        fog: 0.2,
        fogColor: [14, 23, 44],
        night: true
      },
      vx: fromLeft ? 30 : -30,
      vy: 0,
      tx: 0,
      ty: 0,
      retargetAt: 0,
      size,
      seed,
      leaving: false,
      alpha: 1,
      nextSpout: 0.5 + seed * 2,
      nextRipple: 0,
      nextBreath: 1 + seed * 3,
      lastTool: null
    }
    whale.pose.length = this.lengthFor(whale)
    return whale
  }

  private leave(whale: Whale): void {
    if (whale.leaving || !this.layout) {
      if (!this.layout) this.whales.delete(whale.key)
      return
    }
    whale.leaving = true
    whale.tx = whale.pose.x < this.layout.width / 2 ? -whale.pose.length * 2 : this.layout.width + whale.pose.length * 2
    whale.ty = whale.pose.y
  }

  private anchorFor(w: Whale): { x: number; spread: number } {
    const L = this.layout!
    const visible = this.visibleWorkspaces
    const n = Math.max(1, visible.length)
    const i = Math.max(0, visible.findIndex((ws) => ws.id === w.agent.workspaceId))
    const slot = L.width / n
    return { x: slot * (i + 0.5), spread: Math.min(slot * 0.8, L.width * 0.9) }
  }

  private retarget(w: Whale, t: number): void {
    const L = this.layout!
    const { x, spread } = this.anchorFor(w)
    const len = w.pose.length
    const margin = len * 0.6
    const clampX = (v: number) => Math.max(margin, Math.min(L.width - margin, v))
    const state = w.agent.state
    if (needsYou(state)) {
      // Spread the ones waiting at the surface so they do not overlap.
      const waiting = [...this.whales.values()].filter(
        (o) => !o.leaving && this.visible(o) && needsYou(o.agent.state) && o.agent.workspaceId === w.agent.workspaceId
      )
      const k = waiting.indexOf(w)
      const offset = (k - (waiting.length - 1) / 2) * len * 1.15
      w.tx = clampX(x + offset + (w.seed - 0.5) * len * 0.3)
      w.ty = L.surface + len * 0.055
      w.retargetAt = t + 6 + w.seed * 4
    } else if (state === 'done') {
      w.tx = clampX(x + (Math.random() - 0.5) * spread)
      w.ty = sandAt(L, w.tx) - len * 0.17
      w.retargetAt = t + 14 + Math.random() * 10
    } else {
      const top = L.surface + (L.seabed - L.surface) * 0.2 + len * 0.15
      const bottom = L.seabed - len * 0.35
      w.tx = clampX(x + (Math.random() - 0.5) * spread)
      w.ty = top + Math.random() * Math.max(10, bottom - top)
      w.retargetAt = t + 4 + Math.random() * 5
    }
  }

  private placeAtTarget(w: Whale): void {
    if (!this.layout) return
    this.retarget(w, 0)
    w.pose.x = w.tx
    w.pose.y = w.ty
    w.vx = (w.seed - 0.5) * 20
    w.vy = 0
    w.pose.facing = w.seed < 0.5 ? -1 : 1
    w.retargetAt = 1 + w.seed * 3
  }

  update(dt: number, t: number, pal: Palette): void {
    const L = this.layout
    if (!L) return
    this.lastPalette = pal
    const whales = [...this.whales.values()].filter(w => this.visible(w) || w.leaving)
    for (const w of whales) {
      const len = w.pose.length
      const state = w.agent.state
      if (!w.leaving && (t >= w.retargetAt || Math.hypot(w.tx - w.pose.x, w.ty - w.pose.y) < len * 0.25)) {
        if (state === 'working' || t >= w.retargetAt) this.retarget(w, t)
      }
      const maxSpeed = w.leaving ? len * 1.4 : needsYou(state) ? len * 0.9 : state === 'done' ? len * 0.35 : len * 0.95
      const dx = w.tx - w.pose.x
      const dy = w.ty - w.pose.y
      const dist = Math.hypot(dx, dy) || 1
      const arrive = Math.min(1, dist / (len * 1.2))
      let ax = (dx / dist) * maxSpeed * arrive - w.vx
      let ay = (dy / dist) * maxSpeed * arrive - w.vy
      // Keep a body length apart.
      for (const o of whales) {
        if (o === w) continue
        const ox = w.pose.x - o.pose.x
        const oy = w.pose.y - o.pose.y
        const d = Math.hypot(ox, oy)
        const min = (len + o.pose.length) * 0.55
        if (d > 0.01 && d < min) {
          const push = ((min - d) / min) * len * 1.6
          ax += (ox / d) * push
          ay += (oy / d) * push * 0.6
        }
      }
      const k = Math.min(1, dt * 1.4)
      w.vx += ax * k
      w.vy += ay * k
      // Waiting whales bob at the surface.
      if (needsYou(state) && !w.leaving && dist < len * 0.4) w.vy += Math.sin(t * 1.6 + w.seed * 6) * len * 0.02
      w.pose.x += w.vx * dt
      w.pose.y += w.vy * dt
      const floor = sandAt(L, w.pose.x) - len * 0.13
      const ceiling = L.surface + len * 0.03
      if (w.pose.y > floor) {
        w.pose.y = floor
        w.vy = Math.min(0, w.vy)
      }
      if (w.pose.y < ceiling) {
        w.pose.y = ceiling
        w.vy = Math.max(0, w.vy)
      }

      // Turn round slowly, through nose-on, rather than flipping.
      const speed = Math.hypot(w.vx, w.vy)
      if (Math.abs(w.vx) > len * 0.06) {
        const want = Math.sign(w.vx)
        w.pose.facing += Math.max(-dt * 2.6, Math.min(dt * 2.6, want - w.pose.facing))
      }
      const pitch = needsYou(state) && dist < len * 0.5 ? 0 : Math.atan2(w.vy, Math.max(Math.abs(w.vx), len * 0.15))
      const wantPitch = Math.max(-0.45, Math.min(0.45, pitch))
      w.pose.pitch += (wantPitch - w.pose.pitch) * Math.min(1, dt * 3)
      const effort = Math.min(1, speed / (len * 0.9))
      const restful = state === 'done' && !w.leaving
      w.pose.beat = restful ? 0.25 + effort * 0.4 : 0.35 + effort * 0.65
      w.pose.phase += dt * Math.PI * 2 * (restful ? 0.35 : 0.55 + effort * 1.3)
      w.pose.fog = needsYou(state) && !w.leaving
        ? 0.04
        : 0.06 + 0.42 * Math.max(0, Math.min(1, (w.pose.y - L.surface) / (L.seabed - L.surface)))
      w.pose.fogColor = pal.fog
      w.pose.night = pal.night

      if (w.leaving && (w.pose.x < -len * 1.5 || w.pose.x > L.width + len * 1.5)) {
        this.whales.delete(w.key)
        continue
      }

      // A working whale breathes out a few bubbles now and then.
      w.nextBreath -= dt
      if (w.nextBreath <= 0 && state === 'working' && !w.leaving) {
        w.nextBreath = 1.6 + Math.random() * 2.4
        const hole = blowholeOf(w.pose)
        for (let i = 0; i < 2 + Math.floor(Math.random() * 2); i++) {
          this.bubbles.push({ x: hole.x, y: hole.y, r: 0.8 + Math.random() * 1.6, vy: -(14 + Math.random() * 16), wobble: Math.random() * 6, age: -i * 0.1 })
        }
      }

      // A whale that needs you blows at the surface and sends out rings.
      const atSurface = needsYou(state) && !w.leaving && w.pose.y < L.surface + len * 0.2
      if (atSurface) {
        w.nextSpout -= dt
        w.nextRipple -= dt
        if (w.nextSpout <= 0) {
          w.nextSpout = 4 + w.seed * 1.5
          const hole = blowholeOf(w.pose)
          const s = len / 80
          for (let i = 0; i < 26; i++) {
            this.mist.push({
              x: hole.x + (Math.random() - 0.5) * 3,
              y: hole.y,
              vx: (Math.random() - 0.5) * 26 * s,
              vy: -(55 + Math.random() * 60) * s,
              r: 1 + Math.random() * 1.6 * s,
              age: -Math.random() * 0.25,
              life: 1.1 + Math.random() * 0.6
            })
          }
        }
        if (w.nextRipple <= 0) {
          w.nextRipple = 1.8
          this.ripples.push({ x: w.pose.x, age: 0, life: 2.6, color: pal.needs })
        }
      }
    }

    for (const b of this.bubbles) {
      b.age += dt
      if (b.age < 0) continue
      b.y += b.vy * dt
      b.vy -= 6 * dt
      b.x += Math.sin(b.age * 5 + b.wobble) * 8 * dt
    }
    this.bubbles = this.bubbles.filter((b) => b.y > surfaceAt(L, b.x, t) + 1)
    if (this.bubbles.length > 400) this.bubbles.splice(0, this.bubbles.length - 400)

    for (const m of this.mist) {
      m.age += dt
      if (m.age < 0) continue
      m.x += m.vx * dt
      m.y += m.vy * dt
      m.vy += 70 * dt
      m.vx *= 1 - dt * 0.6
      m.r += dt * 2.5
    }
    this.mist = this.mist.filter((m) => m.age < m.life)
    for (const r of this.ripples) r.age += dt
    this.ripples = this.ripples.filter((r) => r.age < r.life)
    for (const f of this.floaters) {
      f.age += dt
      f.y -= 16 * dt
    }
    this.floaters = this.floaters.filter((f) => f.age < f.life)
  }

  /** Whales, deepest first, with their bubbles and the surface effects. */
  draw(ctx: CanvasRenderingContext2D, pal: Palette, t: number): void {
    const L = this.layout
    if (!L) return
    const whales = [...this.whales.values()].filter(w => this.visible(w)).sort((a, b) => b.pose.y - a.pose.y)

    // Shadows on the sand under the resting ones.
    for (const w of whales) {
      const sand = sandAt(L, w.pose.x)
      const gap = sand - w.pose.y
      if (gap > w.pose.length * 0.6) continue
      const a = 0.35 * (1 - gap / (w.pose.length * 0.6))
      ctx.fillStyle = `rgba(0, 0, 0, ${a})`
      ctx.beginPath()
      ctx.ellipse(w.pose.x, sand + 3, w.pose.length * 0.4, w.pose.length * 0.035, 0, 0, Math.PI * 2)
      ctx.fill()
    }

    for (const w of whales) {
      drawOrca(ctx, w.pose)
      // The part under the surface sits in water: tint it, leaving the back and fin above clear.
      if (needsYou(w.agent.state) && !w.leaving) {
        const len = w.pose.length
        ctx.save()
        ctx.beginPath()
        const x0 = w.pose.x - len * 0.75
        const x1 = w.pose.x + len * 0.75
        ctx.moveTo(x0, L.surface + len * 0.5)
        for (let x = x0; x <= x1; x += 4) ctx.lineTo(x, surfaceAt(L, x, t) + 1)
        ctx.lineTo(x1, L.surface + len * 0.5)
        ctx.closePath()
        ctx.clip()
        const [r, g, b] = pal.fog
        const grad = ctx.createLinearGradient(0, L.surface, 0, L.surface + len * 0.3)
        grad.addColorStop(0, `rgba(${r}, ${g}, ${b}, 0.45)`)
        grad.addColorStop(1, `rgba(${r}, ${g}, ${b}, 0.2)`)
        ctx.fillStyle = grad
        ctx.fillRect(x0, L.surface - 4, x1 - x0, len * 0.6)
        ctx.restore()
      }
    }

    // Bubbles: clear centres, bright rims, a highlight.
    for (const b of this.bubbles) {
      if (b.age < 0) continue
      const g = ctx.createRadialGradient(b.x - b.r * 0.3, b.y - b.r * 0.3, b.r * 0.1, b.x, b.y, b.r)
      g.addColorStop(0, 'rgba(255, 255, 255, 0.05)')
      g.addColorStop(0.75, 'rgba(200, 225, 255, 0.12)')
      g.addColorStop(1, 'rgba(220, 240, 255, 0.55)')
      ctx.fillStyle = g
      ctx.beginPath()
      ctx.arc(b.x, b.y, b.r, 0, Math.PI * 2)
      ctx.fill()
      if (b.r > 1.6) {
        ctx.fillStyle = 'rgba(255, 255, 255, 0.7)'
        ctx.beginPath()
        ctx.arc(b.x - b.r * 0.35, b.y - b.r * 0.35, b.r * 0.22, 0, Math.PI * 2)
        ctx.fill()
      }
    }

    // Rings on the surface around a whale that needs you.
    for (const r of this.ripples) {
      const k = r.age / r.life
      ctx.strokeStyle = r.color
      ctx.globalAlpha = (1 - k) * 0.55
      ctx.lineWidth = 1.2
      ctx.beginPath()
      ctx.ellipse(r.x, surfaceAt(L, r.x, t) + 1, 8 + k * 70, 1.5 + k * 6, 0, 0, Math.PI * 2)
      ctx.stroke()
    }
    ctx.globalAlpha = 1

    // Spout.
    for (const m of this.mist) {
      if (m.age < 0) continue
      const k = m.age / m.life
      ctx.fillStyle = pal.night ? `rgba(210, 222, 255, ${(1 - k) * 0.5})` : `rgba(255, 255, 255, ${(1 - k) * 0.75})`
      ctx.beginPath()
      ctx.arc(m.x, m.y, m.r, 0, Math.PI * 2)
      ctx.fill()
    }
  }

  /** Names, states and tool calls, drawn on top of everything. */
  drawLabels(ctx: CanvasRenderingContext2D, pal: Palette, font: string, now: number, hover: string | null): void {
    const L = this.layout
    if (!L) return
    ctx.textAlign = 'center'
    ctx.textBaseline = 'alphabetic'
    for (const w of this.whales.values()) {
      if (w.leaving || !this.visible(w)) continue
      const len = w.pose.length
      const a = w.agent
      const name = agentDisplayName(a)
      const resting = a.state === 'done'
      const lineH = 13
      const y = resting ? w.pose.y - len * 0.2 - lineH : w.pose.y + len * 0.2 + 11
      const state = a.state
      const stateColor = needsYou(state) ? pal.needs : state === 'done' ? pal.done : pal.working
      const recentTool = w.lastTool && now - w.lastTool.at < 6000 && state === 'working' ? w.lastTool : null
      const second = recentTool
        ? this.showToolDetail && recentTool.detail
          ? `${recentTool.tool} ${recentTool.detail}`
          : recentTool.tool
        : `${stateWord(state)} · ${ago(a.since, now)}`
      ctx.globalAlpha = hover && hover !== w.key ? 0.55 : 1
      shadowText(ctx, clipText(ctx, name, len * 2.1, `600 11px ${font}`), w.pose.x, y, pal.text, `600 11px ${font}`)
      shadowText(
        ctx,
        clipText(ctx, second, len * 2.1, `10px ${font}`),
        w.pose.x,
        y + lineH,
        recentTool ? pal.tools[toolKind(recentTool.tool)] : stateColor,
        `10px ${font}`
      )
    }
    ctx.globalAlpha = 1
    for (const f of this.floaters) {
      const k = f.age / f.life
      ctx.globalAlpha = Math.min(1, f.age * 5) * (1 - k * k)
      shadowText(ctx, f.text, f.x, f.y, f.color, `500 10px ${font}`)
    }
    ctx.globalAlpha = 1
  }

  /** Workspace names along the sand under each pod. */
  drawPodNames(ctx: CanvasRenderingContext2D, pal: Palette, font: string): void {
    const L = this.layout
    const visible = this.visibleWorkspaces
    if (!L || visible.length === 0) return
    const n = visible.length
    const slot = L.width / n
    ctx.textAlign = 'center'
    ctx.textBaseline = 'alphabetic'
    visible.forEach((ws, i) => {
      const label = ws.project && ws.project !== ws.name ? `${ws.project} / ${ws.name}` : ws.name
      ctx.globalAlpha = 0.85
      shadowText(ctx, clipText(ctx, label, slot - 12, `500 10px ${font}`), slot * (i + 0.5), L.height - 9, this.podColor(pal, ws.id), `500 10px ${font}`)
    })
    ctx.globalAlpha = 1
  }

  poseOf(key: string): OrcaPose | null {
    return this.whales.get(key)?.pose ?? null
  }
}

export function clipText(ctx: CanvasRenderingContext2D, text: string, max: number, font: string): string {
  ctx.font = font
  if (ctx.measureText(text).width <= max) return text
  let lo = 0
  let hi = text.length
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1
    if (ctx.measureText(`${text.slice(0, mid)}…`).width <= max) lo = mid
    else hi = mid - 1
  }
  return `${text.slice(0, lo)}…`
}

export function shadowText(ctx: CanvasRenderingContext2D, text: string, x: number, y: number, color: string, font: string): void {
  ctx.font = font
  ctx.save()
  ctx.shadowColor = 'rgba(0, 0, 0, 0.75)'
  ctx.shadowBlur = 4
  ctx.shadowOffsetY = 1
  ctx.fillStyle = color
  ctx.fillText(text, x, y)
  ctx.restore()
}
