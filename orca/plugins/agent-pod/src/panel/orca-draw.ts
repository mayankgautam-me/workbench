// Draws one killer whale, side on, from its real proportions: a blunt head, the tall dorsal fin
// of a bull or the curved one of a cow, white eye patch, white throat and belly that sweeps up
// the flank, grey saddle behind the fin, paddle-shaped pectoral fins and flukes. The body
// bends in a travelling wave whose strength grows toward the tail, as a swimming whale's does.

export type OrcaPose = {
  x: number
  y: number
  /** Body length in px, nose to fluke tips. */
  length: number
  /** +1 faces right, -1 left; values between draw the turn (seen nose-on). */
  facing: number
  /** Nose up (negative) or down (positive), radians, before facing. */
  pitch: number
  /** Tail beat phase, radians. */
  phase: number
  /** Tail beat strength, 0..1. */
  beat: number
  /** Dorsal fin: 1 tall and straight (bull), 0 short and curved (cow). */
  fin: number
  /** Water colour laid over the whale by depth, 0..1. */
  fog: number
  fogColor: [number, number, number]
  /** Night or day lighting on the back. */
  night: boolean
}

type Pt = [number, number]

/** Half-height of the body at s (0 nose, 1 tail notch), as a fraction of length. */
function halfHeight(s: number): number {
  if (s <= 0) return 0
  if (s >= 1) return 0
  return 0.118 * Math.pow(Math.sin(Math.PI * Math.pow(s, 0.6)), 0.85)
}

const PEDUNCLE = 0.86

export function drawOrca(ctx: CanvasRenderingContext2D, p: OrcaPose): void {
  const L = p.length
  const N = 30
  // Centreline wave: none at the head, growing toward the tail.
  const wave = (s: number) => p.beat * 0.06 * L * s * s * Math.sin(p.phase - 4.2 * s)
  const xAt = (s: number) => (0.5 - s) * L
  const top: Pt[] = []
  const bottom: Pt[] = []
  for (let i = 0; i <= N; i++) {
    const s = (i / N) * PEDUNCLE
    const c = wave(s)
    const h = halfHeight(s / 0.99) * L
    top.push([xAt(s), c - h * 0.92])
    bottom.push([xAt(s), c + h * 1.08])
  }

  ctx.save()
  ctx.translate(p.x, p.y)
  ctx.rotate(p.pitch * Math.sign(p.facing || 1))
  ctx.scale(Math.abs(p.facing) < 0.08 ? 0.08 * Math.sign(p.facing || 1) : p.facing, 1)

  const smooth = (path: Path2D, pts: Pt[], start: boolean) => {
    if (start) path.moveTo(pts[0][0], pts[0][1])
    else path.lineTo(pts[0][0], pts[0][1])
    for (let i = 1; i < pts.length - 1; i++) {
      const mx = (pts[i][0] + pts[i + 1][0]) / 2
      const my = (pts[i][1] + pts[i + 1][1]) / 2
      path.quadraticCurveTo(pts[i][0], pts[i][1], mx, my)
    }
    const last = pts[pts.length - 1]
    path.lineTo(last[0], last[1])
  }

  // Body outline: along the back to the tail stock, back along the belly to the nose.
  const body = new Path2D()
  const nose = wave(0)
  body.moveTo(xAt(0), nose + 0.012 * L)
  smooth(body, top, false)
  smooth(body, [...bottom].reverse(), false)
  body.closePath()

  // Flukes, at the tail stock, tilted with the beat; flattened to suggest they lie flat.
  const tailS = PEDUNCLE
  const tx = xAt(tailS)
  const ty = wave(tailS)
  const slope = (wave(tailS) - wave(tailS - 0.04)) / (0.04 * L)
  const tilt = Math.atan(slope) * 1.6
  const flukes = new Path2D()
  {
    const cos = Math.cos(tilt)
    const sin = Math.sin(tilt)
    const P = (dx: number, dy: number): Pt => [tx + dx * cos - dy * sin, ty + dx * sin + dy * cos]
    const span = 0.13 * L
    const back = -0.15 * L
    const a = P(0.02 * L, -0.025 * L)
    const tipUp = P(back, -span)
    const notch = P(back * 0.72, 0)
    const tipDown = P(back, span * 0.75)
    const b = P(0.02 * L, 0.025 * L)
    flukes.moveTo(a[0], a[1])
    const c1 = P(-0.05 * L, -span * 0.35)
    flukes.quadraticCurveTo(c1[0], c1[1], tipUp[0], tipUp[1])
    const c2 = P(back * 0.95, -span * 0.4)
    flukes.quadraticCurveTo(c2[0], c2[1], notch[0], notch[1])
    const c3 = P(back * 0.95, span * 0.35)
    flukes.quadraticCurveTo(c3[0], c3[1], tipDown[0], tipDown[1])
    const c4 = P(-0.05 * L, span * 0.3)
    flukes.quadraticCurveTo(c4[0], c4[1], b[0], b[1])
    flukes.closePath()
  }

  // Dorsal fin, rising from the back around s 0.36-0.52.
  const fin = new Path2D()
  {
    const at = (s: number): Pt => top[Math.round((s / PEDUNCLE) * N)]
    const front = at(0.35)
    const rear = at(0.53)
    const height = (0.1 + 0.08 * p.fin) * L
    const sweep = (0.07 - 0.06 * p.fin) * L
    const sway = wave(0.45) * 0.4
    const tip: Pt = [front[0] - 0.09 * L - sweep + sway, front[1] - height]
    fin.moveTo(front[0], front[1] + 0.01 * L)
    // Leading edge: gently convex.
    fin.quadraticCurveTo(front[0] - 0.01 * L, front[1] - height * 0.7, tip[0], tip[1])
    // Trailing edge: concave, curving back down to the back.
    fin.quadraticCurveTo(tip[0] + 0.035 * L, front[1] - height * 0.35, rear[0], rear[1] + 0.01 * L)
    fin.closePath()
  }

  // Pectoral fin: a rounded paddle below the front of the body.
  const pec = new Path2D()
  {
    const s = 0.24
    const i = Math.round((s / PEDUNCLE) * N)
    const base: Pt = [top[i][0], (top[i][1] + bottom[i][1] * 2) / 3]
    const ang = 2.3 + 0.18 * Math.sin(p.phase * 0.5)
    const len = 0.15 * L
    const w = 0.045 * L
    const ex = base[0] + Math.cos(ang) * len
    const ey = base[1] + Math.sin(ang) * len
    const nx = -Math.sin(ang) * w
    const ny = Math.cos(ang) * w
    pec.moveTo(base[0] - nx * 0.5, base[1] - ny * 0.5)
    pec.quadraticCurveTo(base[0] + Math.cos(ang) * len * 0.5 - nx, base[1] + Math.sin(ang) * len * 0.5 - ny, ex, ey)
    pec.quadraticCurveTo(base[0] + Math.cos(ang) * len * 0.55 + nx, base[1] + Math.sin(ang) * len * 0.55 + ny, base[0] + nx * 0.5, base[1] + ny * 0.5)
    pec.closePath()
  }

  const yTop = -0.13 * L
  const yBottom = 0.14 * L
  const skin = ctx.createLinearGradient(0, yTop, 0, yBottom)
  skin.addColorStop(0, p.night ? '#262b38' : '#2d3340')
  skin.addColorStop(0.35, '#11141b')
  skin.addColorStop(1, '#07080b')

  // Far pectoral first (behind the body), then flukes, fin, body.
  ctx.fillStyle = '#07080b'
  ctx.save()
  ctx.translate(0.03 * L, -0.01 * L)
  ctx.globalAlpha = 0.85
  ctx.fill(pec)
  ctx.restore()
  ctx.fillStyle = skin
  ctx.fill(flukes)
  ctx.fill(fin)
  ctx.fill(body)

  // Markings, clipped to the body.
  ctx.save()
  ctx.clip(body)
  const at = (s: number) => Math.round((s / PEDUNCLE) * N)
  const mid = (s: number, k: number): Pt => {
    const i = at(s)
    const c = (top[i][1] + bottom[i][1]) / 2
    const h = (bottom[i][1] - top[i][1]) / 2
    return [top[i][0], c + h * k]
  }
  // Throat, belly and the flank sweep.
  const white = new Path2D()
  {
    const inner: Pt[] = [
      mid(0.02, 0.55),
      mid(0.08, 0.32),
      mid(0.16, 0.42),
      mid(0.28, 0.62),
      mid(0.42, 0.68),
      mid(0.52, 0.45),
      mid(0.6, -0.15),
      mid(0.66, -0.32),
      mid(0.72, 0.05),
      mid(0.78, 0.7),
      mid(0.8, 1.2)
    ]
    smooth(white, inner, true)
    const belly: Pt[] = []
    for (let s = 0.8; s >= 0; s -= 0.04) belly.push(mid(s, 1.3))
    white.lineTo(belly[0][0], belly[0][1])
    for (const pt of belly) white.lineTo(pt[0], pt[1])
    white.closePath()
  }
  const whiteFill = ctx.createLinearGradient(0, -0.05 * L, 0, yBottom)
  whiteFill.addColorStop(0, '#eef2f7')
  whiteFill.addColorStop(1, '#b9c4d2')
  ctx.fillStyle = whiteFill
  ctx.fill(white)

  // Eye patch: an oval above and behind the eye, tilted up toward the back.
  const eye = mid(0.17, -0.38)
  ctx.beginPath()
  ctx.ellipse(eye[0], eye[1], 0.065 * L, 0.02 * L, 0.12, 0, Math.PI * 2)
  ctx.fillStyle = '#e9eef5'
  ctx.fill()

  // Saddle patch behind the fin.
  const saddle = mid(0.56, -0.95)
  ctx.beginPath()
  ctx.ellipse(saddle[0], saddle[1], 0.07 * L, 0.035 * L, 0.05, 0, Math.PI * 2)
  ctx.fillStyle = 'rgba(120, 128, 145, 0.55)'
  ctx.fill()

  // Light along the back.
  const sheen = new Path2D()
  smooth(sheen, top.slice(2, Math.round(N * 0.8)), true)
  ctx.strokeStyle = p.night ? 'rgba(150, 170, 220, 0.28)' : 'rgba(220, 235, 255, 0.4)'
  ctx.lineWidth = Math.max(1, L * 0.012)
  ctx.stroke(sheen)
  ctx.restore()

  // Eye.
  const eyeDot = mid(0.12, -0.1)
  ctx.fillStyle = '#000'
  ctx.beginPath()
  ctx.arc(eyeDot[0], eyeDot[1], Math.max(0.8, L * 0.008), 0, Math.PI * 2)
  ctx.fill()

  // Near pectoral in front of the body.
  ctx.fillStyle = skin
  ctx.fill(pec)

  // Water between the viewer and the whale.
  const silhouette = new Path2D()
  silhouette.addPath(body)
  silhouette.addPath(fin)
  silhouette.addPath(flukes)
  silhouette.addPath(pec)
  if (p.fog > 0.01) {
    const [r, g, b] = p.fogColor
    ctx.fillStyle = `rgba(${r}, ${g}, ${b}, ${Math.min(0.75, p.fog)})`
    ctx.fill(silhouette, 'nonzero')
  }

  ctx.restore()
}

/** A point on the whale (local: +x toward the nose, +y down, in px) in canvas space. */
export function bodyPoint(p: OrcaPose, lx: number, ly: number): { x: number; y: number } {
  const f = Math.abs(p.facing) < 0.08 ? 0.08 * Math.sign(p.facing || 1) : p.facing
  const a = p.pitch * Math.sign(p.facing || 1)
  const x = lx * f
  return {
    x: p.x + x * Math.cos(a) - ly * Math.sin(a),
    y: p.y + x * Math.sin(a) + ly * Math.cos(a)
  }
}

/** The blowhole, where the spout comes from. */
export function blowholeOf(p: OrcaPose): { x: number; y: number } {
  return bodyPoint(p, 0.4 * p.length, -0.105 * p.length)
}

/** The mouth, where working bubbles come from. */
export function mouthOf(p: OrcaPose): { x: number; y: number } {
  return bodyPoint(p, 0.47 * p.length, 0.02 * p.length)
}
