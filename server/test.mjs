// 動いているサーバーに対して、ひと通り確かめる。Barkの代わりも、ここで動かす
//   npx wrangler dev --var BARK:http://127.0.0.1:8799 --var OLD_AGE:0 のあと node test.mjs
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { randomUUID } from 'node:crypto'
import { crc32 } from 'node:zlib'

const server = process.argv[2] ?? 'http://127.0.0.1:8787'
const pushed = []
let barkWorks = true, barkDrops = 0
const bark = createServer((q, s) => {
  let t = ''
  if (barkDrops > 0) { barkDrops--; return q.socket.destroy() }
  q.on('data', d => t += d).on('end', () => { if (barkWorks) pushed.push(JSON.parse(t)); s.statusCode = barkWorks ? 200 : 400; s.end('{}') })
}).listen(8799, '127.0.0.1')

async function call(method, path, { token, body } = {}) {
  const r = await fetch(server + path, { method, headers: token ? { Authorization: `Bearer ${token}` } : {}, body: body && JSON.stringify(body) })
  const text = await r.text()
  let data = text
  try { data = JSON.parse(text) } catch {}
  return { status: r.status, data, type: r.headers.get('content-type') }
}
const person = name => ({ name, icon: 'smile', tint: 'brand' })
const sync = async (token, since, ...ops) => {
  const r = await call('POST', '/sync', { token, body: { since, ops: ops.map(o => ({ op: randomUUID(), ...o })) } })
  assert.equal(r.status, 200, JSON.stringify(r.data))
  return r.data
}
const wait = ms => new Promise(r => setTimeout(r, ms))
const settle = async count => { for (let i = 0; i < (count > 50 ? 8 : 60) && pushed.length < count; i++) await wait(50); await wait(150); return pushed.splice(0) }

// 紐付け
assert.equal((await call('POST', '/couples', { body: { me: { name: '' } } })).status, 400)
const a = (await call('POST', '/couples', { body: { me: { ...person('源'), photo: btoa('jpeg') } } })).data
assert.match(a.invite, /^[2-9A-HJ-NP-Z]{12}$/)
assert.equal((await call('GET', `/i/${a.invite}`)).type, 'text/html; charset=utf-8')
assert.equal((await call('POST', '/join', { body: { invite: a.invite.slice(0, 6) + '222222', me: person('x') } })).status, 404)
assert.equal((await call('POST', '/join', { body: { invite: '222222222222', me: person('x') } })).status, 404)
let r = await sync(a.token, 0)
assert.deepEqual([r.rooms.map(x => x.name), r.rooms.filter(x => x.locked).length, r.members.length, r.invite], [r.rooms.map(x => x.name), 1, 1, a.invite])
assert.deepEqual([...r.rooms].sort((x, y) => y.created - x.created).map(x => x.name), ['メイン', 'ちょいメモ', 'ヒミツのこと'])
const b = (await call('POST', '/join', { body: { invite: a.invite, me: person('心') } })).data
assert.equal(b.me, '2')
assert.equal((await call('POST', '/join', { body: { invite: a.invite, me: person('三人目') } })).status, 404)
assert.equal((await call('DELETE', '/couple', { token: a.token })).status, 409)
assert.equal((await call('POST', '/sync', { token: a.token.slice(0, -1) + (a.token.endsWith('0') ? '1' : '0'), body: { since: 0 } })).status, 401)
assert.equal((await call('POST', '/sync', { body: { since: 0 } })).status, 404)
const room = Object.fromEntries(r.rooms.map(x => [x.name, x.id])), main = room['メイン'], secret = room['ヒミツのこと']
const photo = r.members[0].photo
assert.equal((await call('GET', `/a/${a.token.slice(0, 6)}/${photo}`)).data, 'jpeg')
assert.equal((await call('GET', `/a/${a.token.slice(0, 6)}/${'0'.repeat(64)}`)).status, 404)

// Bark
barkWorks = false
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: 'bbbbbbbbbbbb' } })).status, 422)
// 直接はつながらなくても、別の道から届く
barkWorks = true
barkDrops = 1
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: 'bbbbbbbbbbbb' } })).status, 200)
assert.equal(barkDrops, 0)
barkDrops = 99
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: 'bbbbbbbbbbbb' } })).status, 422)
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: null } })).status, 200)
barkDrops = 0
barkWorks = true
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: 'http://evil' } })).status, 400)
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: 'bbbbbbbbbbbb' } })).status, 200)
assert.equal((await settle(1))[0].device_key, 'bbbbbbbbbbbb')

// アプリが受け取るフォント
const font = await fetch(`${server}/fonts/Mushin.otf`)
assert.deepEqual([font.status, Buffer.from(await font.arrayBuffer()).toString('latin1', 0, 4)], [200, 'OTTO'])
assert.equal((await call('GET', '/fonts/none.ttf')).status, 404)

// 送る、届く、二重に送っても1件
let B = (await sync(b.token, 0)).rev
const send = { op: randomUUID(), t: 'send', id: randomUUID(), room: main, text: 'おはよう' }
await sync(a.token, 0, send); await sync(a.token, 0, send)
let [p, ...others] = await settle(1)
assert.deepEqual([p.title, p.subtitle, p.body, p.url, others.length], ['メッセージが届きました', '@メイン', 'おはよう', `talku://room/${main}`, 0])
// 通知のアイコン。色を入れたPNGとして正しく読める
const iconFile = async p => {
  const r = await fetch(server + new URL(p.icon).pathname), png = Buffer.from(await r.arrayBuffer())
  assert.deepEqual([r.status, r.headers.get('content-type'), png.toString('latin1', 37, 41), png.readUInt32BE(89)], [200, 'image/png', 'PLTE', crc32(png.subarray(37, 89))])
  return [new URL(p.icon).pathname, png.toString('hex', 41, 44), png.toString('hex', 86, 89)]
}
assert.deepEqual(await iconFile(p), ['/icon/room-message-heart-brand.png', 'deeae5', '2f7b5f'])
for (const path of ['room-message-heart-nocolor.png', 'room-nothing-brand.png', 'room-..%2Fface%2Fcat-brand.png', 'x-cat-brand.png']) assert.equal((await call('GET', `/icon/${path}`)).status, 404)
r = await sync(b.token, B)
assert.deepEqual([r.messages.length, r.messages[0].text, r.messages[0].author], [1, 'おはよう', '1'])
// 読むと、相手に既読が伝わり、通知が消える
await sync(b.token, r.rev, { t: 'read', room: main, seq: r.messages[0].seq })
assert.deepEqual((await settle(1)).map(x => [x.id, x.delete]), [[send.id, '1']])
assert.deepEqual((await sync(a.token, r.rev)).reads, [{ room: main, read: r.messages[0].seq }])

// ロックしたルームは件数だけ。同じidで置き換わる
for (const text of ['ひみつ1', 'ひみつ2']) { await sync(a.token, 0, { t: 'send', id: randomUUID(), room: secret, text }); await wait(200) }
assert.deepEqual((await settle(2)).map(x => [x.id, x.subtitle, x.body]), [[secret, '@ヒミツのこと', '1件のメッセージ'], [secret, '@ヒミツのこと', '2件のメッセージ']])

// 通知OFFと、開いているルームには送らない
await sync(b.token, 0, { t: 'pref', room: main, muted: true })
await sync(a.token, 0, { t: 'send', id: randomUUID(), room: main, text: 'しずかに' })
assert.equal((await settle(1)).length, 0)
r = await sync(b.token, 0, { t: 'pref', room: main, muted: false, pinned: true })
assert.deepEqual(r.prefs.find(x => x.room === main).pinned, true)
assert.equal((await sync(a.token, 0)).prefs.length, 0)
const ws = new WebSocket(server.replace('http', 'ws') + '/socket', { headers: { Authorization: `Bearer ${b.token}` } })
const heard = []
ws.onmessage = e => heard.push(e.data)
await new Promise((ok, no) => { ws.onopen = ok; ws.onerror = no })
ws.send(JSON.stringify({ room: main })); ws.send('ping')
await wait(200)
await sync(a.token, 0, { t: 'send', id: randomUUID(), room: main, text: '見てる？' })
assert.equal((await settle(1)).length, 0)
assert.deepEqual([heard[0], /^\d+$/.test(heard[1])], ['pong', true])
// 入力中は、相手にだけそのまま届く
const own = new WebSocket(server.replace('http', 'ws') + '/socket', { headers: { Authorization: `Bearer ${a.token}` } }), echoes = []
own.onmessage = e => echoes.push(e.data)
await new Promise((ok, no) => { own.onopen = ok; own.onerror = no })
heard.length = 0
own.send(JSON.stringify({ typing: main, isOn: true })); own.send(JSON.stringify({ typing: 5, isOn: true })); own.send('{')
await wait(300)
assert.deepEqual([heard.map(x => JSON.parse(x)), echoes], [[{ typing: main, isOn: true }], []])
own.close()
ws.close()

// つぶやきと状況
await sync(a.token, 0, { t: 'note', text: '堺雅人が堺雅人すぎる', emoji: '😂' })
const bath = randomUUID()
await sync(a.token, 0, { t: 'status', kind: 'bath', id: bath })
await sync(a.token, 0, { t: 'status', kind: null, id: randomUUID() })
await sync(a.token, 0, { t: 'status', kind: null, id: bath })
await sync(a.token, 0, { t: 'status', kind: 'other', label: '映画', id: randomUUID() })
p = await settle(4)
assert.deepEqual(p.map(x => x.title), ['源がつぶやきました', '源がお風呂に入りました', '源がお風呂から上がりました', '源が映画を始めました'])
assert.match(p[0].icon, new RegExp(`/a/[A-Z2-9]{6}/${photo}$`))
assert.deepEqual(await Promise.all(p.slice(1).map(iconFile)), ['bath', 'bath', 'shapes'].map(x => [`/icon/status-${x}-brand.png`, '2f7b5f', 'ffffff']))
assert.equal((await sync(a.token, 0, { t: 'note', text: 'あ'.repeat(31) })).refused.length, 1)
r = (await sync(b.token, 0)).members.find(x => x.id === '1')
assert.deepEqual([r.note.text, r.note.emoji, r.status.label], ['堺雅人が堺雅人すぎる', '😂', '映画'])

// ルームは、どちらからでも編集・削除できる
const made = randomUUID().toUpperCase()
await sync(b.token, 0, { t: 'room', id: made, name: '旅行', icon: 'plane', tint: 'sky', locked: false })
await sync(a.token, 0, { t: 'room', id: made, name: '旅行の計画', icon: 'plane', tint: 'sky', locked: true })
assert.deepEqual((await sync(b.token, 0)).rooms.filter(x => x.id === made).map(x => [x.name, x.locked]), [['旅行の計画', true]])
await sync(a.token, 0, { t: 'room.delete', room: made })
r = await sync(b.token, 0, { t: 'send', id: randomUUID(), room: made, text: '遅い' }, { t: 'room', id: made, name: '復活', icon: 'plane', tint: 'sky', locked: false })
assert.deepEqual([r.refused.length, r.rooms.find(x => x.id === made).deleted], [2, true])

// 返信、編集、リアクション、ピン留め、あとで返信
const get = async (token, id) => (await sync(token, 0)).messages.find(x => x.id === id)
const m1 = randomUUID(), m2 = randomUUID()
await sync(a.token, 0, { t: 'send', id: m1, room: main, text: 'なに食べる？' })
await sync(b.token, 0, { t: 'later', id: m1, value: true }, { t: 'react', id: m1, emoji: '❤️' }, { t: 'pin', id: m1, value: true })
r = await get(a.token, m1)
assert.deepEqual([r.later, r.reactions, r.pinned], ['2', { 2: '❤️' }, true])
assert.equal((await sync(a.token, 0, { t: 'unsend', id: m1 })).refused.length, 1, '相手が反応したら取り消せない')
assert.equal((await sync(b.token, 0, { t: 'edit', id: m1, text: '改ざん' })).refused.length, 1, '相手のものは編集できない')
await sync(b.token, 0, { t: 'send', id: m2, room: main, text: 'おすし', reply: m1 })
await sync(a.token, 0, { t: 'edit', id: m1, text: 'なに食べよう？' })
r = await get(a.token, m1)
assert.deepEqual([r.later, r.text, r.edited, (await get(a.token, m2)).reply], [null, 'なに食べよう？', true, m1])

// 自分の画面から削除は相手に影響しない。送信取消は両方から消える
await sync(a.token, 0, { t: 'hide', id: m2 })
assert.deepEqual([(await get(a.token, m2)).gone, (await get(b.token, m2)).gone], [true, false])
const m3 = randomUUID()
await settle(99)
await sync(a.token, 0, { t: 'send', id: m3, room: main, text: 'まちがい' }); await wait(150)
await sync(a.token, 0, { t: 'unsend', id: m3 })
assert.deepEqual((await settle(2)).map(x => [x.id, x.delete]), [[m3, undefined], [m3, '1']])
r = await get(b.token, m3)
assert.deepEqual([r.gone, r.text], [true, ''])
const m4 = randomUUID()
await sync(a.token, 0, { t: 'send', id: m4, room: main, text: '先' })
await sync(b.token, 0, { t: 'send', id: randomUUID(), room: main, text: '後' })
assert.equal((await sync(a.token, 0, { t: 'unsend', id: m4 })).refused.length, 1, '相手が次を送ったら取り消せない')

// ミュートと、内容を隠して送信
await settle(99)
await sync(a.token, 0, { t: 'send', id: randomUUID(), room: main, text: 'しーっ', silent: true })
await sync(a.token, 0, { t: 'send', id: randomUUID(), room: main, text: 'サプライズ', hidden: true })
p = await settle(1)
assert.deepEqual([p.length, /^\d+件のメッセージ$/.test(p[0].body), p[0].id], [1, true, main])

// 送信予約。送られるまで相手には見えず、時刻になると両方に知らせる
const due = randomUUID()
await call('POST', '/bark', { token: a.token, body: { key: 'aaaaaaaaaaaa' } })
await settle(1)
await sync(a.token, 0, { t: 'send', id: due, room: main, text: 'おたんじょうびおめでとう', due: Date.now() + 1500 })
assert.deepEqual([(await get(b.token, due)), (await get(a.token, due)).due > 0], [undefined, true])
p = await settle(2)
assert.deepEqual(p.map(x => [x.device_key, x.title]), [['bbbbbbbbbbbb', 'メッセージが届きました'], ['aaaaaaaaaaaa', '送信予約されたメッセージが送信されました']])
assert.deepEqual([(await get(b.token, due)).text, (await get(a.token, due)).due], ['おたんじょうびおめでとう', null])
const later = randomUUID()
await sync(a.token, 0, { t: 'send', id: later, room: main, text: '来年', due: Date.now() + 3e8 })
await sync(a.token, 0, { t: 'due', id: later, due: Date.now() - 1 })
assert.equal((await settle(2)).length, 2)

// ファイル。大きいものも同じ中身で戻り、取り消すと消える
const put = (token, key, data) => fetch(`${server}/files/${key}`, { method: 'PUT', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/jpeg' }, body: data })
const load = (token, key) => fetch(`${server}/files/${key}`, { headers: { Authorization: `Bearer ${token}` } })
const key = randomUUID(), bytes = new Uint8Array(4_000_000).map((_, i) => (i * 31 + (i >> 9)) & 255)
assert.equal((await put(a.token, key, bytes)).status, 200)
const back = await load(b.token, key)
assert.deepEqual([back.status, back.headers.get('content-type'), Buffer.compare(Buffer.from(await back.arrayBuffer()), Buffer.from(bytes))], [200, 'image/jpeg', 0])
assert.equal((await fetch(`${server}/files/${key}`)).status, 404)
const image = randomUUID()
assert.equal((await sync(a.token, 0, { t: 'send', id: randomUUID(), room: main, kind: 'image', data: { key: randomUUID(), width: 1, height: 1 } })).refused.length, 1)
await sync(a.token, 0, { t: 'send', id: image, room: main, kind: 'image', data: { key, width: 4, height: 3, evil: 1 } })
assert.deepEqual((await get(b.token, image)).data, { key, width: 4, height: 3 })
assert.equal((await settle(1))[0].body, '写真を送信しました')
await sync(a.token, 0, { t: 'unsend', id: image })
assert.equal((await load(a.token, key)).status, 404)

// 昔の写真は小さくできる(ここでは、古さの決まりを0日にしてある)。ピン留めしたもの、小さいもの、送っていないものは選ばれない
const old = async token => (await call('GET', '/old', { token })).data.keys
const shrink = (token, key, data) => fetch(`${server}/files/${key}`, { method: 'PUT', headers: { Authorization: `Bearer ${token}`, 'Content-Type': 'image/heic', 'X-Small': '1' }, body: data })
const [big, pinnedBig, tiny, unsent, plain] = Array.from({ length: 5 }, () => randomUUID()), pinnedID = randomUUID(), bigID = randomUUID()
for (const k of [big, pinnedBig, unsent, plain]) await put(a.token, k, bytes)
await put(a.token, tiny, new Uint8Array(1000))
const photoOf = (k, id = randomUUID()) => ({ t: 'send', id, room: main, kind: 'image', data: { key: k, width: 4, height: 3 } })
await sync(a.token, 0, photoOf(big, bigID), photoOf(pinnedBig, pinnedID), photoOf(tiny), photoOf(plain))
await sync(b.token, 0, { t: 'pin', id: pinnedID, value: true })
await settle(4)
await wait(20)
assert.deepEqual((await old(a.token)).sort(), [big, plain].sort())
assert.equal((await fetch(`${server}/old`)).status, 404)
const before = (await call('GET', '/usage', { token: a.token })).data.files, less = bytes.slice(0, 1_600_000).reverse()
assert.deepEqual([(await shrink(b.token, pinnedBig, less)).status, (await shrink(b.token, tiny, less.slice(0, 9))).status, (await shrink(b.token, big, bytes)).status], [409, 409, 409])
assert.equal((await shrink(b.token, big, less)).status, 200)
const small = await load(a.token, big)
assert.deepEqual([small.headers.get('content-type'), Buffer.compare(Buffer.from(await small.arrayBuffer()), Buffer.from(less))], ['image/heic', 0])
assert.equal(before - (await call('GET', '/usage', { token: a.token })).data.files, 2_400_000)
assert.equal((await shrink(a.token, big, less.slice(0, 9))).status, 409)
assert.equal((await call('POST', '/old', { token: a.token, body: { key: plain } })).status, 200)
assert.deepEqual(await old(a.token), [])
await sync(b.token, 0, { t: 'pin', id: pinnedID, value: false })
assert.deepEqual(await old(a.token), [pinnedBig])

// まとめて送った写真は、1つの通知で枚数が増える
const group = randomUUID(), shots = [randomUUID(), randomUUID(), randomUUID()]
await Promise.all(shots.map(k => put(a.token, k, new Uint8Array(1000))))
await settle(1)
const photo3 = k => ({ t: 'send', id: randomUUID(), room: main, kind: 'image', data: { key: k, width: 4, height: 3, group } })
await sync(a.token, 0, photo3(shots[0]))
await sync(a.token, 0, photo3(shots[1]), photo3(shots[2]))
assert.deepEqual((await settle(2)).map(p => [p.id, p.body]), [[group, '写真を送信しました'], [group, '写真を3枚送信しました']])
assert.equal((await sync(a.token, 0, { ...photo3(shots[0]), data: { key: shots[0], width: 4, height: 3, group: 'x%' } })).refused.length, 1)

// スタンプ。一覧から消しても、送ったものは残る
const art = randomUUID(), sticker = randomUUID(), used = randomUUID()
await put(b.token, art, new Uint8Array(1000))
await sync(b.token, 0, { t: 'sticker', id: sticker, key: art }, { t: 'send', id: used, room: main, kind: 'sticker', data: { key: art, width: 9, height: 9 } }, { t: 'send', id: randomUUID(), room: main, kind: 'sticker', data: { icon: 'cat', tint: 'rose' } }, { t: 'send', id: randomUUID(), room: main, kind: 'location', data: { lat: 35.6, lng: 139.7, name: '東京駅' } })
assert.equal((await sync(a.token, 0)).stickers.filter(x => !x.deleted).length, 1)
await sync(a.token, 0, { t: 'sticker.delete', id: sticker })
assert.deepEqual([(await sync(b.token, 0)).stickers[0].deleted, (await load(a.token, art)).status], [true, 200])

// 記念日
r = await sync(a.token, 0, { t: 'date', id: 'start', name: '付き合った日', icon: 'heart', tint: 'rose', day: '2026-02-30', yearly: true }, { t: 'date', id: 'start', name: '付き合った日', icon: 'heart', tint: 'rose', day: '2026-02-14', yearly: true })
assert.deepEqual([r.refused.length, r.dates.map(x => [x.id, x.day, x.yearly])], [1, [['start', '2026-02-14', true]]])
await sync(b.token, 0, { t: 'date.delete', id: 'start' })
assert.equal((await sync(a.token, 0)).dates[0].deleted, true)
await settle(99)

// 「@」でほかのルームにも送ったもの。余計な欄は落とし、形の違うものは断る
const told = randomUUID(), copy = randomUUID(), memoRoom = room['ちょいメモ'], mentions = [{ room: memoRoom, name: 'ちょいメモ' }]
r = await sync(a.token, 0, { t: 'send', id: told, room: main, text: '@ちょいメモ 牛乳', data: { mentions: [{ ...mentions[0], evil: 1 }], evil: 1 } },
  { t: 'send', id: copy, room: memoRoom, text: '牛乳', silent: true, data: { from: main } },
  { t: 'send', id: randomUUID(), room: main, text: 'x', data: { mentions: [{ room: 1, name: 'x' }] } }, { t: 'send', id: randomUUID(), room: main, text: 'x', data: { from: {} } })
assert.equal(r.refused.length, 2)
assert.deepEqual([(await get(b.token, told)).data, (await get(b.token, copy)).data], [{ mentions }, { from: main }])
assert.deepEqual((await settle(1)).map(p => [p.subtitle, p.body]), [['@メイン', '@ちょいメモ 牛乳']])

// 知らせの受け取り方
const alerts = { t: 'alerts', message: true, note: false, status: true, date: true, body: false, sound: 'glass', quiet: null }
assert.equal((await sync(b.token, 0, { ...alerts, sound: '../x' }, { ...alerts, quiet: { from: 1, to: 1 } }, { ...alerts, body: 1 })).refused.length, 3)
r = await sync(b.token, 0, alerts)
assert.deepEqual([r.members.find(x => x.id === '2').alerts.sound, 'alerts' in r.members.find(x => x.id === '1')], ['glass', false])
await sync(a.token, 0, { t: 'note', text: 'しずか' }, { t: 'send', id: randomUUID(), room: main, text: '中身は出ない' })
p = await settle(1)
assert.deepEqual([p.length, /^\d+件のメッセージ$/.test(p[0].body), p[0].sound], [1, true, 'glass'])
await sync(b.token, 0, { ...alerts, body: true, sound: null, quiet: { from: 0, to: 1439 } })
await sync(a.token, 0, { t: 'send', id: randomUUID(), room: main, text: 'おやすみ' })
p = await settle(1)
assert.deepEqual([p.length, p[0].body, p[0].level ?? (new Date(Date.now() + 9 * 3600e3).toISOString().slice(11, 16) === '23:59' ? 'passive' : '')], [1, 'おやすみ', 'passive'])
await sync(b.token, 0, { ...alerts, message: false, status: false })
await sync(a.token, 0, { t: 'send', id: randomUUID(), room: main, text: '届かない' }, { t: 'status', id: randomUUID(), kind: 'meal' })
assert.equal((await settle(0)).length, 0)
await sync(b.token, 0, { ...alerts, note: true, body: true, sound: null })

// 写真のない人は、選んだ顔のアイコンで知らせる
await sync(b.token, 0, { t: 'note', text: 'ねむい' })
assert.deepEqual((await Promise.all((await settle(1)).map(iconFile))).map(x => x[0]), ['/icon/face-smile-brand.png'])

// 使っている容量
const use = (await call('GET', '/usage', { token: a.token })).data
assert.deepEqual([use.files > 0, use.count > 0, use.limit, use.messages > 10], [true, true, 800_000_000, true])
assert.equal((await call('GET', '/usage')).status, 404)

// 多いときは分けて受け取り、抜けも重なりもない
for (let n = 0; n < 11; n++) await sync(a.token, 0, ...Array.from({ length: 50 }, (_, i) => ({ t: 'send', id: randomUUID(), room: room['ちょいメモ'], text: `${n * 50 + i}` })))
let since = 0, all = [], pages = 0
do { r = await sync(b.token, since); since = r.rev; all.push(...r.messages); pages++ } while (r.more)
const memo = all.filter(x => x.room === memoRoom && x.id !== copy).map(x => +x.text)
assert.deepEqual([pages, memo.length, memo.every((x, i) => x === i)], [2, 550, true])

// 入れ直したときは、相手に招待し直してもらうと同じ席に戻れる。前の鍵は使えなくなる
const again = (await call('POST', '/invite', { token: a.token })).data.invite
const b2 = (await call('POST', '/join', { body: { invite: again, me: person('心') } })).data
assert.deepEqual([b2.me, (await call('POST', '/sync', { token: b.token, body: { since: 0 } })).status], ['2', 401])
assert.ok((await sync(b2.token, 0)).messages.length > 0)

// 相手が来る前ならやめられる
const c = (await call('POST', '/couples', { body: { me: person('c') } })).data
assert.equal((await call('DELETE', '/couple', { token: c.token })).status, 200)
assert.equal((await call('POST', '/sync', { token: c.token, body: { since: 0 } })).status, 401)
assert.equal((await call('POST', '/join', { body: { invite: c.invite, me: person('d') } })).status, 404)

// 紐付けを解除しても、相手にはトークが残る。招待してもらえば戻れる
const full = async token => {
  const found = { rev: 0, members: [], messages: [] }
  for (let r = { more: true }; r.more;) {
    r = await sync(token, found.rev)
    found.rev = r.rev
    found.members.push(...r.members)
    found.messages.push(...r.messages.filter(x => !x.gone))
  }
  return found
}
const many = (await full(a.token)).messages.length
await sync(b2.token, 0, { t: 'send', id: randomUUID(), room: memoRoom, text: 'まだ送られない', due: Date.now() + 3_600_000 })
since = (await full(a.token)).rev
assert.equal((await call('POST', '/leave', { token: b2.token })).status, 200)
assert.equal((await call('POST', '/sync', { token: b2.token, body: { since: 0 } })).status, 401)
assert.equal((await call('POST', '/leave', { token: b2.token })).status, 401)
assert.deepEqual((await sync(a.token, since)).members.map(x => [x.id, x.name, x.gone, x.notifies]), [['2', '心', true, false]])
assert.equal((await full(a.token)).messages.length, many)
const b3 = (await call('POST', '/join', { body: { invite: (await call('POST', '/invite', { token: a.token })).data.invite, me: person('心') } })).data
r = await full(b3.token)
assert.deepEqual([b3.me, r.members.map(x => x.gone), r.messages.some(x => x.text === 'まだ送られない')], ['2', [false, false], false])
// 2人とも抜けたら、全部消える
const last = (await call('POST', '/invite', { token: b3.token })).data.invite
assert.equal((await call('POST', '/leave', { token: b3.token })).status, 200)
assert.equal((await call('POST', '/join', { body: { invite: last, me: person('x') } })).status, 404)
assert.equal((await call('POST', '/leave', { token: a.token })).status, 200)
assert.equal((await call('POST', '/sync', { token: a.token, body: { since: 0 } })).status, 401)

bark.close(); bark.closeAllConnections()
console.log('OK')
