// 動いているサーバーに対して、ひと通り確かめる。Barkの代わりも、ここで動かす
//   npx wrangler dev --var BARK:http://127.0.0.1:8799 のあと node test.mjs
import assert from 'node:assert/strict'
import { createServer } from 'node:http'
import { randomUUID } from 'node:crypto'

const server = process.argv[2] ?? 'http://127.0.0.1:8787'
const pushed = []
let barkWorks = true
const bark = createServer((q, s) => {
  let t = ''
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
const settle = async count => { for (let i = 0; i < 60 && pushed.length < count; i++) await wait(50); await wait(150); return pushed.splice(0) }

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
barkWorks = true
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: 'http://evil' } })).status, 400)
assert.equal((await call('POST', '/bark', { token: b.token, body: { key: 'bbbbbbbbbbbb' } })).status, 200)
assert.equal((await settle(1))[0].device_key, 'bbbbbbbbbbbb')

// 送る、届く、二重に送っても1件
let B = (await sync(b.token, 0)).rev
const send = { op: randomUUID(), t: 'send', id: randomUUID(), room: main, text: 'おはよう' }
await sync(a.token, 0, send); await sync(a.token, 0, send)
let [p, ...others] = await settle(1)
assert.deepEqual([p.title, p.subtitle, p.body, p.url, others.length], ['メッセージが届きました', '@メイン', 'おはよう', `talku://room/${main}`, 0])
assert.match(p.icon, new RegExp(`/a/[A-Z2-9]{6}/${photo}$`))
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
ws.close()

// つぶやきと状況
await sync(a.token, 0, { t: 'note', text: '堺雅人が堺雅人すぎる', emoji: '😂' })
const bath = randomUUID()
await sync(a.token, 0, { t: 'status', kind: 'bath', id: bath })
await sync(a.token, 0, { t: 'status', kind: null, id: randomUUID() })
await sync(a.token, 0, { t: 'status', kind: null, id: bath })
await sync(a.token, 0, { t: 'status', kind: 'other', label: '映画', id: randomUUID() })
assert.deepEqual((await settle(4)).map(x => x.title), ['源がつぶやきました', '源がお風呂に入りました', '源がお風呂から上がりました', '源が映画を始めました'])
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

// 多いときは分けて受け取り、抜けも重なりもない
for (let n = 0; n < 11; n++) await sync(a.token, 0, ...Array.from({ length: 50 }, (_, i) => ({ t: 'send', id: randomUUID(), room: room['ちょいメモ'], text: `${n * 50 + i}` })))
let since = 0, all = [], pages = 0
do { r = await sync(b.token, since); since = r.rev; all.push(...r.messages); pages++ } while (r.more)
const memo = all.filter(x => x.room === room['ちょいメモ']).map(x => +x.text)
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

bark.close(); bark.closeAllConnections()
console.log('OK')
