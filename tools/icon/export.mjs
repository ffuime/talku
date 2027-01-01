// node tools/icon/export.mjs [形の名前]  →  アプリアイコンの light / dark / tinted を書き出す。1枚に数十秒かかる
import { curve, looks, png, render } from './glass.mjs'
import { shapes } from './shapes.mjs'

const shape = curve(...shapes[process.argv[2] ?? 'flow'], 300), folder = new URL('../../Talku/Assets.xcassets/AppIcon.appiconset/', import.meta.url)
for (const name of ['light', 'dark']) {
  const pixels = render(shape, looks[name], 1024)
  png(new URL(`${name}.png`, folder), pixels, 1024)
  if (name !== 'dark') continue
  // 色合いを付ける表示のときは、iOSが色を乗せるので白黒で渡す
  for (let i = 0; i < pixels.length; i += 4) pixels.fill(Math.round(pixels[i] * 0.299 + pixels[i + 1] * 0.587 + pixels[i + 2] * 0.114), i, i + 3)
  png(new URL('tinted.png', folder), pixels, 1024)
}
