// The sea itself: sky, moving surface, light shafts, drifting particles, kelp, sand and the light
// that plays on it. Nothing here knows about agents.
import type { Palette } from './palette'

export type Layout = {
  width: number
  height: number
  /** Resting y of the sea surface. */
  surface: number
  /** y where the sand starts (its highest point). */
  seabed: number
}

type Snow = { x: number; y: number; r: number; speed: number; drift: number; depth: number }
type Kelp = { x: number; height: number; phase: number; front: boolean; leaves: number }
type Rock = { x: number; w: number; h: number }
type Star = { x: number; y: number; r: number; phase: number }

function rand(seed: number): () => number {
  let s = seed >>> 0
  return () => {
    s = (s * 1664525 + 1013904223) >>> 0
    return s / 4294967296
  }
}

export function layoutFor(width: number, height: number): Layout {
  const surface = Math.round(Math.max(44, height * 0.13))
  const seabed = Math.round(height - Math.max(36, height * 0.1))
  return { width, height, surface, seabed }
}

/** Height of the surface at x, time t (seconds). */
export function surfaceAt(layout: Layout, x: number, t: number): number {
  return (
    layout.surface +
    Math.sin(x * 0.021 + t * 1.1) * 2.2 +
    Math.sin(x * 0.047 - t * 1.7) * 1.2 +
    Math.sin(x * 0.009 + t * 0.4) * 1.6
  )
}

/** Height of the sand at x: low dunes. */
export function sandAt(layout: Layout, x: number): number {
  const { seabed, height } = layout
  const depth = height - seabed
  return seabed + depth * (0.18 + 0.12 * Math.sin(x * 0.011 + 1.3) + 0.06 * Math.sin(x * 0.037))
}

export class Scene {
  private snow: Snow[] = []
  private kelp: Kelp[] = []
  private rocks: Rock[] = []
  private stars: Star[] = []
  private layout: Layout = layoutFor(1, 1)

  resize(layout: Layout): void {
    this.layout = layout
    const r = rand(7)
    const area = layout.width * (layout.seabed - layout.surface)
    const snowCount = Math.min(140, Math.round(area / 2600))
    this.snow = Array.from({ length: snowCount }, () => {
      const depth = r()
      return {
        x: r() * layout.width,
        y: layout.surface + r() * (layout.seabed - layout.surface),
        r: 0.4 + depth * 1.1,
        speed: 3 + depth * 6,
        drift: (r() - 0.5) * 4,
        depth
      }
    })
    const kelpCount = Math.max(3, Math.round(layout.width / 70))
    this.kelp = Array.from({ length: kelpCount }, (_, i) => ({
      x: ((i + 0.3 + r() * 0.5) / kelpCount) * layout.width,
      height: (layout.seabed - layout.surface) * (0.22 + r() * 0.38),
      phase: r() * Math.PI * 2,
      front: r() < 0.25,
      leaves: 5 + Math.floor(r() * 5)
    }))
    const rockCount = Math.max(2, Math.round(layout.width / 120))
    this.rocks = Array.from({ length: rockCount }, () => ({
      x: r() * layout.width,
      w: 18 + r() * 40,
      h: 8 + r() * 16
    }))
    this.stars = Array.from({ length: Math.round(layout.width / 9) }, () => ({
      x: r() * layout.width,
      y: r() * layout.surface * 0.85,
      r: 0.3 + r() * 0.8,
      phase: r() * Math.PI * 2
    }))
  }

  update(dt: number): void {
    const { surface, seabed, width } = this.layout
    for (const p of this.snow) {
      p.y += p.speed * dt
      p.x += p.drift * dt
      if (p.y > seabed) {
        p.y = surface + 4
        p.x = Math.random() * width
      }
      if (p.x < 0) p.x += width
      if (p.x > width) p.x -= width
    }
  }

  /** Everything behind the orcas. */
  drawBack(ctx: CanvasRenderingContext2D, pal: Palette, t: number): void {
    const L = this.layout
    const { width, height, surface } = L

    // Sky.
    const sky = ctx.createLinearGradient(0, 0, 0, surface)
    sky.addColorStop(0, pal.skyTop)
    sky.addColorStop(1, pal.skyBottom)
    ctx.fillStyle = sky
    ctx.fillRect(0, 0, width, surface + 6)
    if (pal.night) {
      for (const s of this.stars) {
        ctx.globalAlpha = 0.35 + 0.35 * Math.sin(t * 1.3 + s.phase)
        ctx.fillStyle = '#c0caf5'
        ctx.beginPath()
        ctx.arc(s.x, s.y, s.r, 0, Math.PI * 2)
        ctx.fill()
      }
      ctx.globalAlpha = 1
      // Moon glow, top right.
      const mx = width * 0.82
      const my = surface * 0.32
      const glow = ctx.createRadialGradient(mx, my, 0, mx, my, surface * 0.9)
      glow.addColorStop(0, 'rgba(192, 202, 245, 0.22)')
      glow.addColorStop(1, 'rgba(192, 202, 245, 0)')
      ctx.fillStyle = glow
      ctx.fillRect(0, 0, width, surface)
      ctx.fillStyle = '#d5dcf7'
      ctx.beginPath()
      ctx.arc(mx, my, Math.max(5, surface * 0.11), 0, Math.PI * 2)
      ctx.fill()
    }

    // Water body, below the moving surface.
    ctx.save()
    ctx.beginPath()
    ctx.moveTo(0, height)
    for (let x = 0; x <= width; x += 6) ctx.lineTo(x, surfaceAt(L, x, t))
    ctx.lineTo(width, height)
    ctx.closePath()
    const water = ctx.createLinearGradient(0, surface, 0, height)
    water.addColorStop(0, pal.water[0])
    water.addColorStop(0.3, pal.water[1])
    water.addColorStop(0.7, pal.water[2])
    water.addColorStop(1, pal.water[3])
    ctx.fillStyle = water
    ctx.fill()
    ctx.clip()

    // Light shafts from the surface, swaying slowly.
    ctx.globalCompositeOperation = 'lighter'
    const shafts = Math.max(4, Math.round(width / 80))
    for (let i = 0; i < shafts; i++) {
      const base = ((i + 0.5) / shafts) * width + Math.sin(t * 0.13 + i * 1.7) * 30
      const spread = 18 + 14 * Math.sin(i * 2.3)
      const lean = 40 + 30 * Math.sin(i * 1.1)
      const reach = surface + (height - surface) * (0.55 + 0.3 * Math.sin(i * 0.9))
      const alpha = 0.5 + 0.5 * Math.sin(t * 0.35 + i * 2.1)
      const g = ctx.createLinearGradient(0, surface, 0, reach)
      g.addColorStop(0, pal.ray)
      g.addColorStop(1, 'rgba(0, 0, 0, 0)')
      ctx.globalAlpha = alpha
      ctx.fillStyle = g
      ctx.beginPath()
      ctx.moveTo(base - spread * 0.4, surface)
      ctx.lineTo(base + spread * 0.4, surface)
      ctx.lineTo(base + lean + spread * 1.6, reach)
      ctx.lineTo(base + lean - spread * 1.6, reach)
      ctx.closePath()
      ctx.fill()
    }
    ctx.globalAlpha = 1
    ctx.globalCompositeOperation = 'source-over'

    // Distant particles (the nearer half is drawn in front of the orcas).
    this.drawSnow(ctx, pal, false)

    // Back kelp.
    for (const k of this.kelp) if (!k.front) this.drawKelp(ctx, pal, k, t)
    ctx.restore()

    this.drawSand(ctx, pal, t)
  }

  /** Things in front of the orcas: near particles, front kelp, the surface sheen. */
  drawFront(ctx: CanvasRenderingContext2D, pal: Palette, t: number): void {
    const L = this.layout
    ctx.save()
    ctx.beginPath()
    ctx.rect(0, L.surface - 4, L.width, L.height)
    ctx.clip()
    this.drawSnow(ctx, pal, true)
    for (const k of this.kelp) if (k.front) this.drawKelp(ctx, pal, k, t)
    ctx.restore()

    // Surface line: a bright, broken sheen.
    ctx.lineWidth = 1.2
    ctx.strokeStyle = pal.night ? 'rgba(169, 177, 214, 0.35)' : 'rgba(255, 255, 255, 0.7)'
    ctx.beginPath()
    for (let x = 0; x <= L.width; x += 4) {
      const y = surfaceAt(L, x, t)
      if (x === 0) ctx.moveTo(x, y)
      else ctx.lineTo(x, y)
    }
    ctx.stroke()
    ctx.lineWidth = 1
    for (let x = 0; x < L.width; x += 11) {
      const a = Math.max(0, Math.sin(x * 0.13 + t * 2.2) * Math.sin(x * 0.031 - t * 0.7))
      if (a < 0.3) continue
      ctx.strokeStyle = pal.night ? `rgba(192, 202, 245, ${a * 0.35})` : `rgba(255, 255, 255, ${a * 0.6})`
      const y = surfaceAt(L, x, t) + 2.5
      ctx.beginPath()
      ctx.moveTo(x, y)
      ctx.lineTo(x + 5, y)
      ctx.stroke()
    }
  }

  private drawSnow(ctx: CanvasRenderingContext2D, pal: Palette, near: boolean): void {
    ctx.fillStyle = pal.snow
    for (const p of this.snow) {
      if (near !== p.depth > 0.6) continue
      ctx.globalAlpha = 0.3 + p.depth * 0.6
      ctx.beginPath()
      ctx.arc(p.x, p.y, p.r, 0, Math.PI * 2)
      ctx.fill()
    }
    ctx.globalAlpha = 1
  }

  private drawKelp(ctx: CanvasRenderingContext2D, pal: Palette, k: Kelp, t: number): void {
    const L = this.layout
    const baseY = sandAt(L, k.x) + 4
    const segments = 14
    const sway = (i: number) =>
      Math.sin(t * 0.7 + k.phase + i * 0.35) * (i / segments) ** 1.4 * 18 +
      Math.sin(t * 0.31 + k.phase) * (i / segments) * 10
    ctx.strokeStyle = k.front ? pal.kelpFront : pal.kelpBack
    ctx.fillStyle = ctx.strokeStyle
    ctx.globalAlpha = k.front ? 0.95 : 0.7
    ctx.lineWidth = k.front ? 3 : 2
    ctx.lineCap = 'round'
    ctx.beginPath()
    ctx.moveTo(k.x, baseY)
    const points: [number, number][] = []
    for (let i = 1; i <= segments; i++) {
      const px = k.x + sway(i)
      const py = baseY - (k.height * i) / segments
      points.push([px, py])
      ctx.lineTo(px, py)
    }
    ctx.stroke()
    // Blades along the stalk, alternating sides.
    for (let j = 0; j < k.leaves; j++) {
      const idx = Math.min(points.length - 1, Math.floor(((j + 1) / (k.leaves + 1)) * points.length))
      const [px, py] = points[idx]
      const side = j % 2 === 0 ? 1 : -1
      const len = (k.front ? 16 : 12) * (1 - j / (k.leaves * 1.6))
      const flutter = Math.sin(t * 1.4 + k.phase + j) * 0.25
      const ang = -Math.PI / 2 + side * (0.9 + flutter)
      ctx.beginPath()
      ctx.moveTo(px, py)
      ctx.quadraticCurveTo(
        px + Math.cos(ang - side * 0.4) * len * 0.6,
        py + Math.sin(ang - side * 0.4) * len * 0.6 + 3,
        px + Math.cos(ang) * len,
        py + Math.sin(ang) * len
      )
      ctx.quadraticCurveTo(
        px + Math.cos(ang + side * 0.3) * len * 0.5,
        py + Math.sin(ang + side * 0.3) * len * 0.5 - 2,
        px,
        py
      )
      ctx.fill()
    }
    ctx.globalAlpha = 1
  }

  private drawSand(ctx: CanvasRenderingContext2D, pal: Palette, t: number): void {
    const L = this.layout
    const { width, height, seabed } = L
    ctx.save()
    ctx.beginPath()
    ctx.moveTo(0, height)
    for (let x = 0; x <= width; x += 6) ctx.lineTo(x, sandAt(L, x))
    ctx.lineTo(width, height)
    ctx.closePath()
    const sand = ctx.createLinearGradient(0, seabed, 0, height)
    sand.addColorStop(0, pal.sandTop)
    sand.addColorStop(1, pal.sandBottom)
    ctx.fillStyle = sand
    ctx.fill()
    ctx.clip()

    // Caustics: soft moving patches of light on the sand.
    ctx.globalCompositeOperation = 'lighter'
    ctx.fillStyle = pal.caustic
    for (let i = 0; i < Math.round(width / 26); i++) {
      const x = ((i * 53.7 + t * (6 + (i % 3) * 3)) % (width + 40)) - 20
      const y = seabed + (height - seabed) * (0.25 + 0.6 * ((i * 0.618) % 1))
      const r = 6 + 5 * Math.sin(t * 0.9 + i)
      ctx.beginPath()
      ctx.ellipse(x, y, r * 1.8, r * 0.5, 0, 0, Math.PI * 2)
      ctx.fill()
    }
    ctx.globalCompositeOperation = 'source-over'

    for (const r of this.rocks) {
      const y = sandAt(L, r.x) + r.h * 0.35
      ctx.fillStyle = pal.rock
      ctx.beginPath()
      ctx.ellipse(r.x, y, r.w / 2, r.h / 2, 0, Math.PI, 0)
      ctx.fill()
    }
    ctx.restore()

    // Crest of the dunes.
    ctx.strokeStyle = pal.sandEdge
    ctx.lineWidth = 1
    ctx.beginPath()
    for (let x = 0; x <= width; x += 6) {
      const y = sandAt(L, x)
      if (x === 0) ctx.moveTo(x, y)
      else ctx.lineTo(x, y)
    }
    ctx.stroke()
  }
}
