// 1本の線を、重なると透けるガラスの管として描く
import { writeFileSync } from 'node:fs'
import { deflateSync } from 'node:zlib'

const clamp = (v, a = 0, b = 1) => Math.min(b, Math.max(a, v))
const mix = (a, b, t) => a + (b - a) * t
const smooth = (a, b, v) => { const t = clamp((v - a) / (b - a)); return t * t * (3 - 2 * t) }
const hex = (h) => [16, 8, 0].map((s) => (((h >> s) & 255) / 255) ** 2.2)
const mix3 = (a, b, t) => [mix(a[0], b[0], t), mix(a[1], b[1], t), mix(a[2], b[2], t)]
const add = (a, b, k = 1) => [a[0] + b[0] * k, a[1] + b[1] * k, a[2] + b[2] * k]

/// "M x y C ..." を細かい点に分ける。width(t) は太さの半分
export function curve(path, width, count = 420) {
  const n = path.match(/-?\d+(\.\d+)?/g).map(Number)
  const fine = []
  for (let i = 0; i + 7 < n.length; i += 6) {
    const p = n.slice(i, i + 8)
    for (let k = i ? 1 : 0; k <= 200; k++) {
      const t = k / 200, u = 1 - t
      const b = [u * u * u, 3 * u * u * t, 3 * u * t * t, t * t * t]
      fine.push([b[0] * p[0] + b[1] * p[2] + b[2] * p[4] + b[3] * p[6], b[0] * p[1] + b[1] * p[3] + b[2] * p[5] + b[3] * p[7]])
    }
  }
  let total = 0
  const at = fine.map((p, i) => (total += i ? Math.hypot(p[0] - fine[i - 1][0], p[1] - fine[i - 1][1]) : 0))
  const out = []
  for (let i = 0, j = 0; i < count; i++) {
    const want = (total * i) / (count - 1)
    while (j < fine.length - 2 && at[j + 1] < want) j++
    const f = clamp((want - at[j]) / Math.max(1e-6, at[j + 1] - at[j])), t = i / (count - 1)
    out.push({ x: mix(fine[j][0], fine[j + 1][0], f), y: mix(fine[j][1], fine[j + 1][1], f), r: width(t), t })
  }
  return out
}

/// その升目の近くを通る点の番号。遠い点は数えずに済ませる
function near(c, x, y) {
  c.cells ??= new Map()
  const i = Math.floor(x / 24), j = Math.floor(y / 24), key = i * 4096 + j
  let found = c.cells.get(key)
  if (!found) c.cells.set(key, found = [...c.keys()].filter((n) => (Math.hypot(i * 24 + 12 - c[n].x, j * 24 + 12 - c[n].y) - 24) / c[n].r < 2.1))
  return found
}

/// その点の上にある線を、下から順に
function hits(c, x, y, reach) {
  const list = [], s = (i) => c[i] ? Math.hypot(x - c[i].x, y - c[i].y) / c[i].r : Infinity
  let at = -2, now = Infinity, next = Infinity
  for (const i of near(c, x, y)) {
    const before = i === at + 1 ? now : s(i - 1)
    now = i === at + 1 ? next : s(i)
    next = s(i + 1)
    at = i
    if (now < reach && now <= before && now < next) {
      // 点と点のあいだまで詰める
      let best = null
      for (const [a, b] of [[i - 1, i], [i, i + 1]]) {
        if (a < 0 || b >= c.length) continue
        const A = c[a], B = c[b], dx = B.x - A.x, dy = B.y - A.y
        const f = clamp(((x - A.x) * dx + (y - A.y) * dy) / (dx * dx + dy * dy))
        const px = A.x + dx * f, py = A.y + dy * f, r = mix(A.r, B.r, f), d = Math.hypot(x - px, y - py)
        if (!best || d / r < best.s) best = { s: d / r, r, t: mix(A.t, B.t, f), nx: d ? (x - px) / d : 0, ny: d ? (y - py) / d : 0 }
      }
      if (best && best.s < reach) list.push(best)
    }
  }
  return list.sort((a, b) => a.t - b.t)
}

const light = (() => { const v = [-0.46, -0.72, 0.62], l = Math.hypot(...v); return v.map((q) => q / l) })()

export function render(c, look, size, ss = 2) {
  const pixels = Buffer.alloc(size * size * 4)
  const gap = look.gap ?? 0.07
  const back = (x, y) => {
    const g = mix3(look.top, look.bottom, smooth(0, 1024, y * 0.86 + x * 0.14))
    const glow = Math.exp(-(((x - 400) / 420) ** 2 + ((y - 250) / 330) ** 2))
    return add(g, look.glow, glow)
  }
  const shade = (x, y, t) => {
    // 光は左上から。線の影が右下へ落ち、まん中には集まった光が残る
    let dark = 0, lit = 0
    for (const h of hits(c, x - look.fall * 0.62, y - look.fall, 2.1)) if (h.t > t + gap || t < 0) {
      dark = Math.max(dark, smooth(1.9, 0.45, h.s) * mix(0.35, 1, smooth(18, 56, h.r)))
      lit = Math.max(lit, smooth(0.62, 0, h.s) * smooth(34, 60, h.r))
    }
    return [dark, lit]
  }
  const sky = (x, y, z) => {
    // 写り込む光。左上に大きな面、右下に細い面
    const a = smooth(0.52, 0.94, x * light[0] + y * light[1] + z * light[2])
    const b = smooth(0.8, 0.97, x * 0.62 + y * 0.7 + z * 0.35)
    return 0.04 + a * 2.1 + b * 1.1 + smooth(0.2, -0.9, y) * 0.22
  }
  const color = (x, y, under, depth) => {
    const all = hits(c, x, y, 1).filter((h) => h.t < under)
    const h = all[all.length - 1]
    const t = h ? h.t : -1
    if (!h) {
      const [dark, lit] = shade(x, y, -1)
      const base = back(x, y)
      return add(mix3(base, look.shadow, dark * look.dark), look.caustic, lit * look.lit)
    }
    const n = look.round, s = Math.min(0.9985, h.s), high = look.high
    const k = (1 - s ** n) ** (1 / n), slope = high * (s ** (n - 1)) * (1 - s ** n) ** (1 / n - 1)
    const len = Math.hypot(slope, 1), nx = (h.nx * slope) / len, ny = (h.ny * slope) / len, nz = 1 / len
    // 中を通る光は、縁ほど大きく曲がる
    const bend = h.r * look.bend * (0.35 + k * high)
    const out = [0, 0, 0]
    if (depth < 1 && s > 0.45) for (let i = 0; i < 3; i++) {
      const q = bend * (1 + (i - 1) * look.split)
      out[i] = color(x - nx * q, y - ny * q, h.t - gap, depth + 1)[i]
    } else { const q = color(x - nx * bend, y - ny * bend, h.t - gap, depth + 1); out[0] = q[0]; out[1] = q[1]; out[2] = q[2] }
    // ガラスの色。厚い所ほど濃い
    const [dark] = shade(x, y, h.t)
    let p = mix3(out, look.glass(h.t, x, y), mix(look.milk[0], look.milk[1], smooth(0.2, 0.9, h.t)) * (0.72 + 0.28 * k))
    p = mix3(p, look.shadow, dark * look.dark * 0.62)
    // 縁の内側は、光の当たらない側だけ沈む
    const side = nx * light[0] + ny * light[1]
    p = mix3(p, look.deep, smooth(0.25, 1, Math.hypot(nx, ny)) * (0.3 - side * 0.3) * look.edge)
    // 下側の縁にたまる光
    p = add(p, look.inner, smooth(0.3, 0.98, -side) * smooth(0.99, 0.72, s) * 0.5)
    const f = 0.045 + 0.955 * (1 - nz) ** 4.2
    const rx = 2 * nz * nx, ry = 2 * nz * ny, rz = 2 * nz * nz - 1
    p = add(p, [1, 1, 1], sky(rx, ry, rz) * f * look.shine)
    // 左上の縁に沿う、細い光
    const spec = Math.max(0, nx * light[0] + ny * light[1] + nz * light[2])
    p = add(p, [1, 1, 1], spec ** 46 * look.spec)
    // 面の中にも、上から下への明るさの流れを付ける
    p = mix3(p, [1, 1, 1], smooth(0.9, 0, h.s) * smooth(0.1, -0.5, h.ny * h.s + h.nx * h.s * 0.6) * look.sheen)
    // 縁をなぞる光。光の向きと、その反対側が明るい
    const rim = smooth(0.82, 0.93, s) * smooth(1.0, 0.95, s)
    p = add(p, look.rim, rim * (0.16 + Math.abs(side) ** 1.6 * (side > 0 ? 1.25 : 0.8)))
    return p
  }
  for (let j = 0; j < size; j++) for (let i = 0; i < size; i++) {
    const sum = [0, 0, 0]
    for (let a = 0; a < ss; a++) for (let b = 0; b < ss; b++) {
      const p = color(((i + (a + 0.5) / ss) * 1024) / size, ((j + (b + 0.5) / ss) * 1024) / size, 2, 0)
      for (let q = 0; q < 3; q++) sum[q] += clamp(p[q], 0, 1)
    }
    for (let q = 0; q < 3; q++) pixels[(j * size + i) * 4 + q] = Math.round(255 * (sum[q] / (ss * ss)) ** (1 / 2.2))
    pixels[(j * size + i) * 4 + 3] = 255
  }
  return pixels
}

export function png(file, pixels, w, h = w) {
  const table = Array.from({ length: 256 }, (_, n) => { for (let k = 0; k < 8; k++) n = n & 1 ? 0xedb88320 ^ (n >>> 1) : n >>> 1; return n >>> 0 })
  const chunk = (name, data) => {
    const body = Buffer.concat([Buffer.from(name), data]), out = Buffer.alloc(8 + body.length)
    out.writeUInt32BE(data.length); body.copy(out, 4)
    let c = 0xffffffff
    for (const v of body) c = table[(c ^ v) & 255] ^ (c >>> 8)
    out.writeUInt32BE((c ^ 0xffffffff) >>> 0, 4 + body.length)
    return out
  }
  const head = Buffer.alloc(13); head.writeUInt32BE(w); head.writeUInt32BE(h, 4); head[8] = 8; head[9] = 2
  const raw = Buffer.alloc(h * (w * 3 + 1))
  for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) pixels.copy(raw, j * (w * 3 + 1) + 1 + i * 3, (j * w + i) * 4, (j * w + i) * 4 + 3)
  writeFileSync(file, Buffer.concat([Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]), chunk('IHDR', head), chunk('IDAT', deflateSync(raw)), chunk('IEND', Buffer.alloc(0))]))
}

export const looks = {
  light: {
    top: hex(0x3f9a78), bottom: hex(0x0f3a2d), glow: [0.05, 0.16, 0.1], shadow: hex(0x041c14), deep: hex(0x0f5a42), caustic: [0.1, 0.34, 0.22], inner: [0.34, 0.8, 0.6], rim: [0.85, 1, 0.94],
    glass: (t) => mix3(hex(0x8fe6c3), hex(0xffffff), smooth(0.1, 0.85, t)), milk: [0.4, 0.74], sheen: 0.16, dark: 0.62, lit: 0.9, fall: 32, round: 2.15, high: 1, bend: 0.8, split: 0.1, shine: 1.1, spec: 1.1, edge: 1.1,
  },
  pearl: {
    top: hex(0xffffff), bottom: hex(0xd3e6dd), glow: [0, 0, 0], shadow: hex(0x4f8a73), deep: hex(0x06402c), caustic: [0.0, 0.2, 0.1], inner: [0.1, 0.7, 0.45], rim: [0.6, 1, 0.84],
    glass: (t) => mix3(hex(0x63d6ab), hex(0x0a5a3f), smooth(0.1, 0.9, t)), milk: [0.66, 0.84], sheen: 0.05, dark: 0.5, lit: 0.6, fall: 32, round: 2.15, high: 1, bend: 0.8, split: 0.1, shine: 1.1, spec: 1.1, edge: 0.9,
  },
  dark: {
    top: hex(0x12271f), bottom: hex(0x040807), glow: [0.004, 0.035, 0.022], shadow: hex(0x000201), deep: hex(0x04281b), caustic: [0.02, 0.18, 0.11], inner: [0.14, 0.7, 0.46], rim: [0.55, 1, 0.82],
    glass: (t) => mix3(hex(0x17855f), hex(0xc4ffe8), smooth(0.1, 0.9, t)), milk: [0.5, 0.72], sheen: 0.12, dark: 0.7, lit: 0.9, fall: 32, round: 2.15, high: 1, bend: 0.8, split: 0.1, shine: 1.1, spec: 1.1, edge: 1.1,
  },
}
