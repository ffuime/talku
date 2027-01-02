// 通知に出すアイコンを server/assets に書き出す。export-qicons.mjs でアイコンを変えたら、これも実行する。
//   node tools/export-notice-icons.mjs [ChromeかEdgeの場所]
// 1つのアイコンにつきPNGを1枚だけ作る。中身は「地の色から絵の色まで」の16段階で、色はサーバーが配るときに入れる
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'
import { crc32, deflateSync } from 'node:zlib'

const root = path.join(import.meta.dirname, '..'), out = path.join(root, 'server/assets'), SIZE = 168
const read = file => fs.readFileSync(path.join(root, file), 'utf8')
const browser = process.argv[2] ?? 'C:/Program Files (x86)/Microsoft/Edge/Application/msedge.exe'
// 見た目ごとの、絵の入った場所・名前の終わり・絵の大きさ(アプリの RoomIcon、Face、StatusBadge と同じ)
const looks = { room: ['Talku/Assets.xcassets/Qicons', '-duotone', 0.56], face: ['Talku/Assets.xcassets/Qicons', '-fill', 0.6], status: ['Shared/Shared.xcassets', '-fill', 0.52] }
// 顔の形にはプロフィールで選べるものだけを使う
const avatars = new Set(read('Talku/Components/IconCatalog.swift').match(/static let avatar: \[String\] = \[([\s\S]*?)\]/)[1].match(/[a-z0-9-]+/g))

const jobs = []
for (const [look, [folder, end, scale]] of Object.entries(looks)) {
  for (const dir of fs.readdirSync(path.join(root, folder))) {
    const name = dir.match(new RegExp(`^q-(.+)${end}\\.imageset$`))?.[1]
    if (name && (look !== 'face' || avatars.has(name))) jobs.push({ file: `${look}/${name}.png`, scale, svg: read(`${folder}/${dir}/q-${name}${end}.svg`) })
  }
}

const page = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'talku-')), 'page.html')
fs.writeFileSync(page, `<!doctype html><pre></pre><script>
const jobs = ${JSON.stringify(jobs.map(({ svg, scale }) => [svg, scale]))}, size = ${SIZE}
const canvas = Object.assign(document.createElement('canvas'), { width: size, height: size }), pen = canvas.getContext('2d', { willReadFrequently: true })
document.querySelector('pre').textContent = jobs.map(([svg, scale]) => {
  pen.setTransform(1, 0, 0, 1, 0, 0)
  pen.clearRect(0, 0, size, size)
  const side = size * scale, from = (size - side) / 2
  pen.setTransform(side / 24, 0, 0, side / 24, from, from)
  for (const p of new DOMParser().parseFromString(svg, 'image/svg+xml').querySelectorAll('path')) {
    pen.globalAlpha = Number(p.getAttribute('opacity') ?? 1)
    pen.fill(new Path2D(p.getAttribute('d')))
  }
  const data = pen.getImageData(0, 0, size, size).data
  let text = ''
  for (let i = 3; i < data.length; i += 4) text += Math.round(data[i] / 17).toString(16)
  return text
}).join(' ')
</script>`)
const dom = execFileSync(browser, ['--headless', '--disable-gpu', `--user-data-dir=${path.dirname(page)}`, '--dump-dom', `file:///${page.replaceAll('\\', '/')}`], { maxBuffer: 1 << 28, encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] })
const images = dom.match(/<pre>([0-9a-f ]+)<\/pre>/)[1].split(' ')
if (images.length !== jobs.length) throw new Error('書き出せないアイコンがあります')

const chunk = (type, data) => {
  const body = Buffer.concat([Buffer.from(type), data]), size = Buffer.alloc(4), crc = Buffer.alloc(4)
  size.writeUInt32BE(data.length)
  crc.writeUInt32BE(crc32(body))
  return Buffer.concat([size, body, crc])
}
const head = Buffer.from([0, 0, 0, SIZE, 0, 0, 0, SIZE, 4, 3, 0, 0, 0])
for (const look in looks) fs.rmSync(path.join(out, look), { recursive: true, force: true })
let total = 0
jobs.forEach(({ file }, i) => {
  const rows = images[i].match(new RegExp(`.{${SIZE}}`, 'g')).map(row => Buffer.from(`00${row}`, 'hex'))
  const png = Buffer.concat([Buffer.from('89504e470d0a1a0a', 'hex'), chunk('IHDR', head), chunk('PLTE', Buffer.alloc(48)), chunk('IDAT', deflateSync(Buffer.concat(rows), { level: 9 })), chunk('IEND', Buffer.alloc(0))])
  fs.mkdirSync(path.join(out, path.dirname(file)), { recursive: true })
  fs.writeFileSync(path.join(out, file), png)
  total += png.length
})

const tints = [...read('Talku/Model/Tint.swift').matchAll(/case \.(\w+): \("[^"]+", 0x([0-9A-F]{6}),/g)].map(([, name, hex]) => `${name}: 0x${hex.toLowerCase()}`)
fs.writeFileSync(path.join(root, 'server/tints.js'), `// tools/export-notice-icons.mjs が Tint.swift から書き出す。手で直さない\nexport const TINTS = {\n  ${tints.join(', ').replace(/(.{100,}?), /g, '$1,\n  ')},\n}\n`)
console.log(`${jobs.length} 個、合わせて ${Math.round(total / 1000)} KB`)
