// node tools/icon/export.mjs [light か dark]  →  アプリアイコンの light / dark / tinted と、1色のSVG(黒・白)を書き出す
import { writeFileSync } from 'node:fs'
import { looks, png, render } from './glass.mjs'
import { letter } from './shapes.mjs'

const line = letter(), thin = letter(200), folder = new URL('../../Talku/Assets.xcassets/AppIcon.appiconset/', import.meta.url)
for (const name of process.argv[2] ? [process.argv[2]] : ['light', 'dark']) {
  const pixels = render(line, looks[name], 1024)
  png(new URL(`${name}.png`, folder), pixels, 1024)
  if (name !== 'dark') continue
  // 色合いを付ける表示のときは、iOSが色を乗せるので白黒で渡す
  for (let i = 0; i < pixels.length; i += 4) pixels.fill(Math.round(pixels[i] * 0.299 + pixels[i + 1] * 0.587 + pixels[i + 2] * 0.114), i, i + 3)
  png(new URL('tinted.png', folder), pixels, 1024)
}

// 線の両わきをなぞって、1つの面にする
const side = (way) => thin.map((p, i) => {
  const a = thin[Math.max(0, i - 1)], b = thin[Math.min(thin.length - 1, i + 1)], d = Math.hypot(b.x - a.x, b.y - a.y)
  return `${(p.x - ((b.y - a.y) / d) * p.r * way).toFixed(1)} ${(p.y + ((b.x - a.x) / d) * p.r * way).toFixed(1)}`
})
const first = line[0].r.toFixed(1), last = line.at(-1).r.toFixed(1), left = side(1), right = side(-1).reverse()
const shape = `M${left.join('L')}A${last} ${last} 0 0 0 ${right[0]}L${right.slice(1).join('L')}A${first} ${first} 0 0 0 ${left[0]}Z`
for (const [name, color] of [['black', '#000'], ['white', '#fff']]) {
  writeFileSync(new URL(`${name}.svg`, import.meta.url), `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><path fill="${color}" d="${shape}"/></svg>\n`)
}
