// Talku のサーバー。カップル1組につき Couple を1つ使い、トークの保存・配信と、Barkへの通知を受け持つ
import { DurableObject } from 'cloudflare:workers'

const LIMIT = { couples: 100, body: 1_000_000, ops: 50, text: 4000, rooms: 200, photo: 200_000, page: 500 }
const ALPHABET = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ'
const NAME = /^[2-9A-HJ-NP-Z]{6}$/
const INVITE = /^[2-9A-HJ-NP-Z]{12}$/
const HASH = /^[0-9a-f]{64}$/
const UUID = /^[0-9A-Fa-f-]{36}$/

const STATUS = {
  bath: ['お風呂に入りました', 'お風呂から上がりました'],
  move: ['移動を始めました', '移動を終えました'],
  meal: ['ごはんを食べ始めました', 'ごはんを食べ終わりました'],
  study: ['勉強を始めました', '勉強を終えました'],
  free: ['ひまになりました', 'ひまではなくなりました'],
  other: null,
}
const statusText = ({ kind, label }, end) => kind === 'other' ? `${label}を${end ? '終えました' : '始めました'}` : STATUS[kind][end ? 1 : 0]

class Refusal extends Error {
  constructor(status, error) { super(error); this.status = status }
}

const json = (body, status = 200) => Response.json(body, { status, headers: { 'Cache-Control': 'no-store' } })
const random = length => Array.from(crypto.getRandomValues(new Uint8Array(length)), b => ALPHABET[b % 32]).join('')
const hex = bytes => Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('')
const digest = async text => hex(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text)))
const isText = (value, max) => typeof value === 'string' && value.length <= max
const need = ok => { if (!ok) throw new Refusal(400, 'bad_request') }

async function read(request) {
  const text = await request.text()
  if (text.length > LIMIT.body) throw new Refusal(413, 'too_large')
  let value
  try { value = JSON.parse(text) } catch { throw new Refusal(400, 'bad_request') }
  need(value && typeof value === 'object')
  return value
}

function checkProfile(me) {
  need(me && isText(me.name, 30) && me.name.trim() && isText(me.icon, 40) && isText(me.tint, 30))
  need(me.photo == null || (isText(me.photo, LIMIT.photo) && /^[A-Za-z0-9+/=]*$/.test(me.photo)))
  return me
}

/** 組の数を数えるだけ。誰でも作れるので、無料枠を使い切られないように上限を置く */
export class Registry extends DurableObject {
  async admit(name) {
    const all = await this.ctx.storage.get('names') ?? []
    if (all.includes(name)) return 'taken'
    if (all.length >= LIMIT.couples) return 'full'
    await this.ctx.storage.put('names', [...all, name])
    return 'ok'
  }

  async release(name) {
    const all = await this.ctx.storage.get('names') ?? []
    await this.ctx.storage.put('names', all.filter(n => n !== name))
  }
}

export class Couple extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env)
    this.sql = ctx.storage.sql
    // 存在しない名前で呼ばれただけのときは、何も書き込まない
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'))
    this.exists = this.sql.exec("SELECT 1 FROM sqlite_master WHERE name = 'members'").toArray().length > 0
  }

  rows(query, ...values) { return this.sql.exec(query, ...values).toArray() }
  first(query, ...values) { return this.rows(query, ...values)[0] }
  get info() { return this.first('SELECT * FROM info') }
  nextRev() { return this.first('UPDATE info SET rev = rev + 1 RETURNING rev').rev }

  // MARK: 紐付け

  async create(name, me) {
    if (this.exists) throw new Refusal(409, 'taken')
    const pin = random(6), token = hex(crypto.getRandomValues(new Uint8Array(32))), hash = await digest(token), now = Date.now()
    const photo = await this.photoHash(me.photo)
    this.ctx.storage.transactionSync(() => {
      this.sql.exec(`
        CREATE TABLE info (name TEXT NOT NULL, pin TEXT, seat TEXT, rev INTEGER NOT NULL, created INTEGER NOT NULL);
        CREATE TABLE members (id TEXT PRIMARY KEY, token TEXT NOT NULL, rev INTEGER NOT NULL, name TEXT NOT NULL, icon TEXT NOT NULL, tint TEXT NOT NULL,
          photo TEXT, photo_hash TEXT, bark TEXT, note TEXT, status TEXT) WITHOUT ROWID;
        CREATE TABLE rooms (id TEXT PRIMARY KEY, rev INTEGER NOT NULL, name TEXT NOT NULL, icon TEXT NOT NULL, tint TEXT NOT NULL,
          locked INTEGER NOT NULL, created INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
        CREATE TABLE prefs (room TEXT NOT NULL, member TEXT NOT NULL, rev INTEGER NOT NULL, pinned INTEGER NOT NULL DEFAULT 0, hidden INTEGER NOT NULL DEFAULT 0,
          muted INTEGER NOT NULL DEFAULT 0, read INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (room, member)) WITHOUT ROWID;
        CREATE TABLE messages (id TEXT PRIMARY KEY, room TEXT NOT NULL, author TEXT NOT NULL, seq INTEGER NOT NULL, rev INTEGER NOT NULL,
          sent INTEGER NOT NULL, text TEXT NOT NULL) WITHOUT ROWID;
        CREATE INDEX messages_rev ON messages (rev);
        CREATE INDEX messages_room ON messages (room, seq);
        CREATE TABLE ops (id TEXT PRIMARY KEY, at INTEGER NOT NULL) WITHOUT ROWID;
        CREATE TABLE pushed (member TEXT NOT NULL, room TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY (member, room, id)) WITHOUT ROWID;`)
      this.sql.exec('INSERT INTO info VALUES (?, ?, ?, 1, ?)', name, pin, '2', now)
      this.seat('1', hash, me, photo, 1)
      const rooms = [['メイン', 'message-heart', 'brand', 0], ['ちょいメモ', 'sticky-note', 'amber', 0], ['ヒミツのこと', 'key', 'rose', 1]]
      rooms.forEach(([title, icon, tint, locked], i) =>
        // 並びが作った順(新しいものが上)になるので、メインがいちばん上になるようにずらす
        this.sql.exec('INSERT INTO rooms (id, rev, name, icon, tint, locked, created) VALUES (?, 1, ?, ?, ?, ?, ?)', crypto.randomUUID().toUpperCase(), title, icon, tint, locked, now - i))
    })
    this.exists = true
    return { token: `${name}.${token}`, me: '1', invite: name + pin }
  }

  seat(id, token, me, photo, rev) {
    this.sql.exec(`INSERT INTO members (id, token, rev, name, icon, tint, photo, photo_hash) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT (id) DO UPDATE SET token = excluded.token, rev = excluded.rev, name = excluded.name, icon = excluded.icon, tint = excluded.tint,
        photo = excluded.photo, photo_hash = excluded.photo_hash, bark = NULL`, id, token, rev, me.name.trim(), me.icon, me.tint, me.photo ?? null, photo)
  }

  async photoHash(photo) { return photo ? await digest(`${crypto.randomUUID()}${photo}`) : null }

  async join(pin, me) {
    const token = hex(crypto.getRandomValues(new Uint8Array(32))), hash = await digest(token), photo = await this.photoHash(me.photo)
    const info = this.exists ? this.info : null
    if (!info || !info.pin || info.pin !== pin) throw new Refusal(404, 'no_invite')
    // 2人そろったら招待は無効になる。3人目は入れない
    this.ctx.storage.transactionSync(() => {
      this.seat(info.seat, hash, me, photo, this.nextRev())
      this.sql.exec('UPDATE info SET pin = NULL, seat = NULL')
    })
    this.dropSockets(info.seat)
    this.broadcast()
    return { token: `${info.name}.${token}`, me: info.seat }
  }

  /** 相手の席への招待。相手が機種変更や入れ直しで入れなくなったときも、ここから同じ席に戻れる */
  invite(me) {
    const pin = random(6)
    this.sql.exec('UPDATE info SET pin = ?, seat = ?', pin, me === '1' ? '2' : '1')
    return { invite: this.info.name + pin }
  }

  /** 相手がまだ来ていないうちだけ、やめられる */
  async cancel() {
    if (this.rows('SELECT 1 FROM members').length > 1) throw new Refusal(409, 'paired')
    const { name } = this.info
    this.ctx.getWebSockets().forEach(ws => ws.close(4001, 'closed'))
    this.exists = false
    await this.ctx.storage.deleteAll()
    await this.env.REGISTRY.get(this.env.REGISTRY.idFromName('all')).release(name)
    return {}
  }

  // MARK: やり取り

  async fetch(request) {
    try {
      return await this.route(request)
    } catch (error) {
      if (error instanceof Refusal) return json({ error: error.message }, error.status)
      console.error(error)
      return json({ error: 'server' }, 500)
    }
  }

  async route(request) {
    const { pathname } = new URL(request.url), { method } = request
    const [, first, second] = pathname.split('/')
    if (method === 'POST' && first === 'couples') {
      const { name, me } = await read(request)
      return json(await this.create(name, checkProfile(me)))
    }
    if (method === 'POST' && first === 'join') {
      const { pin, me } = await read(request)
      return json(await this.join(pin, checkProfile(me)))
    }
    if (!this.exists) throw new Refusal(401, 'not_member')
    if (method === 'GET' && first === 'a') return this.photo(second)

    const hash = await digest(request.headers.get('X-Token') ?? '')
    const me = this.first('SELECT id FROM members WHERE token = ?', hash)?.id
    if (!me) throw new Refusal(401, 'not_member')
    if (method === 'POST' && first === 'sync') return json(await this.sync(me, await read(request)))
    if (method === 'GET' && first === 'socket') return this.socket(request, me)
    if (method === 'POST' && first === 'bark') return json(await this.setBark(me, await read(request)))
    if (method === 'POST' && first === 'invite') return json(this.invite(me))
    if (method === 'DELETE' && first === 'couple') return json(await this.cancel())
    throw new Refusal(404, 'not_found')
  }

  photo(hash) {
    const row = HASH.test(hash ?? '') && this.first('SELECT photo FROM members WHERE photo_hash = ?', hash)
    if (!row) throw new Refusal(404, 'not_found')
    return new Response(Uint8Array.from(atob(row.photo), c => c.charCodeAt(0)), {
      headers: { 'Content-Type': 'image/jpeg', 'Cache-Control': 'private, max-age=31536000, immutable', 'X-Content-Type-Options': 'nosniff' },
    })
  }

  /** 手元の操作を受け取り、前回から変わったものを返す */
  async sync(me, { since, ops = [] }) {
    need(Number.isInteger(since) && since >= 0 && Array.isArray(ops) && ops.length <= LIMIT.ops)
    const before = this.info.rev, pushes = [], refused = []
    for (const op of ops) {
      need(op && isText(op.op, 36) && UUID.test(op.op))
      // 返事が届かずに送り直されたものは、もう一度行わない
      if (this.first('SELECT 1 FROM ops WHERE id = ?', op.op)) continue
      const photo = op.t === 'profile' ? await this.photoHash(op.photo) : null
      try {
        this.ctx.storage.transactionSync(() => {
          this.apply(me, op, pushes, photo)
          this.sql.exec('INSERT OR IGNORE INTO ops VALUES (?, ?)', op.op, Date.now())
        })
      } catch (error) {
        if (!(error instanceof Refusal)) throw error
        refused.push(op.op)
      }
    }
    if (ops.length) this.sql.exec('DELETE FROM ops WHERE at < ?', Date.now() - 30 * 86_400_000)
    if (this.info.rev !== before) this.broadcast(me)
    if (pushes.length) this.ctx.waitUntil(this.notify(me, pushes))
    return { ...this.changes(me, since), refused }
  }

  changes(me, since) {
    const { rev, pin, name, seat } = this.info
    const messages = this.rows('SELECT id, room, author, seq, rev, sent, text FROM messages WHERE rev > ? ORDER BY rev LIMIT ?', since, LIMIT.page + 1)
    const more = messages.length > LIMIT.page
    if (more) messages.pop()
    const upto = more ? messages.at(-1).rev : rev
    return {
      rev: upto, more, messages,
      invite: pin && seat !== me ? name + pin : null,
      members: this.rows(`SELECT id, name, icon, tint, photo_hash AS photo, note, status, bark IS NOT NULL AS notifies FROM members WHERE rev > ? AND rev <= ?`, since, upto)
        .map(m => ({ ...m, note: JSON.parse(m.note), status: JSON.parse(m.status), notifies: !!m.notifies })),
      rooms: this.rows('SELECT id, name, icon, tint, locked, created, deleted FROM rooms WHERE rev > ? AND rev <= ?', since, upto)
        .map(r => ({ ...r, locked: !!r.locked, deleted: !!r.deleted })),
      prefs: this.rows('SELECT room, pinned, hidden, muted, read FROM prefs WHERE member = ? AND rev > ? AND rev <= ?', me, since, upto)
        .map(p => ({ ...p, pinned: !!p.pinned, hidden: !!p.hidden, muted: !!p.muted })),
      reads: this.rows('SELECT room, read FROM prefs WHERE member != ? AND rev > ? AND rev <= ?', me, since, upto),
    }
  }

  apply(me, op, pushes, photo) {
    const room = id => {
      const found = isText(id, 36) && this.first('SELECT * FROM rooms WHERE id = ? AND deleted = 0', id)
      if (!found) throw new Refusal(404, 'no_room')
      return found
    }
    const pref = (id, column, value) => {
      room(id)
      this.sql.exec(`INSERT INTO prefs (room, member, rev, ${column}) VALUES (?, ?, ?, ?) ON CONFLICT (room, member) DO UPDATE SET rev = excluded.rev, ${column} = excluded.${column}`,
        id, me, this.nextRev(), value)
    }
    switch (op.t) {
      case 'send': {
        need(isText(op.id, 36) && UUID.test(op.id) && isText(op.text, LIMIT.text) && op.text.trim())
        room(op.room)
        if (this.first('SELECT 1 FROM messages WHERE id = ?', op.id)) return
        const rev = this.nextRev()
        this.sql.exec('INSERT INTO messages VALUES (?, ?, ?, ?, ?, ?, ?)', op.id, op.room, me, rev, rev, Date.now(), op.text)
        pushes.push({ type: 'message', room: op.room, id: op.id, text: op.text })
        return
      }
      case 'read': {
        need(Number.isInteger(op.seq) && op.seq >= 0)
        const seq = Math.min(op.seq, this.info.rev)
        if (seq <= (this.first('SELECT read FROM prefs WHERE room = ? AND member = ?', op.room, me)?.read ?? 0)) return
        pref(op.room, 'read', seq)
        pushes.push({ type: 'read', room: op.room })
        return
      }
      case 'pref':
        for (const key of ['pinned', 'hidden', 'muted']) if (typeof op[key] === 'boolean') pref(op.room, key, op[key] ? 1 : 0)
        return
      case 'room': {
        need(isText(op.id, 36) && UUID.test(op.id) && isText(op.name, 30) && op.name.trim() && isText(op.icon, 40) && isText(op.tint, 30) && typeof op.locked === 'boolean')
        const found = this.first('SELECT deleted FROM rooms WHERE id = ?', op.id)
        // 相手が消したルームを、古い編集で生き返らせない
        if (found?.deleted) throw new Refusal(404, 'no_room')
        if (!found && this.first('SELECT count(*) AS n FROM rooms WHERE deleted = 0').n >= LIMIT.rooms) throw new Refusal(507, 'full')
        this.sql.exec(`INSERT INTO rooms (id, rev, name, icon, tint, locked, created) VALUES (?, ?, ?, ?, ?, ?, ?)
          ON CONFLICT (id) DO UPDATE SET rev = excluded.rev, name = excluded.name, icon = excluded.icon, tint = excluded.tint, locked = excluded.locked`,
          op.id, this.nextRev(), op.name.trim(), op.icon, op.tint, op.locked ? 1 : 0, Date.now())
        return
      }
      case 'room.delete':
        room(op.room)
        this.sql.exec('UPDATE rooms SET deleted = 1, rev = ? WHERE id = ?', this.nextRev(), op.room)
        this.sql.exec('DELETE FROM messages WHERE room = ?', op.room)
        this.sql.exec('DELETE FROM prefs WHERE room = ?', op.room)
        pushes.push({ type: 'gone', room: op.room })
        return
      case 'profile':
        checkProfile(op)
        // photo が無ければ今のまま、空文字なら外す
        if (op.photo) this.sql.exec('UPDATE members SET photo = ?, photo_hash = ? WHERE id = ?', op.photo, photo, me)
        if (op.photo === '') this.sql.exec('UPDATE members SET photo = NULL, photo_hash = NULL WHERE id = ?', me)
        this.sql.exec('UPDATE members SET name = ?, icon = ?, tint = ?, rev = ? WHERE id = ?', op.name.trim(), op.icon, op.tint, this.nextRev(), me)
        return
      case 'note': {
        const clear = op.text === '' && !op.emoji
        need(isText(op.text, 120) && [...new Intl.Segmenter('ja').segment(op.text)].length <= 30 && (op.emoji == null || isText(op.emoji, 32)))
        this.sql.exec('UPDATE members SET note = ?, rev = ? WHERE id = ?', clear ? null : JSON.stringify({ text: op.text, emoji: op.emoji ?? null, at: Date.now() }), this.nextRev(), me)
        if (!clear) pushes.push({ type: 'note', text: [op.emoji, op.text].filter(Boolean).join(' ') })
        return
      }
      case 'status': {
        const now = JSON.parse(this.first('SELECT status FROM members WHERE id = ?', me).status)
        if (op.kind == null) {
          // 別の状況にもう変わっていたら、古い終了ボタンでは終わらせない
          if (!now || (op.id && op.id !== now.id)) return
          this.sql.exec('UPDATE members SET status = NULL, rev = ? WHERE id = ?', this.nextRev(), me)
          pushes.push({ type: 'status', text: statusText(now, true) })
          return
        }
        need(Object.hasOwn(STATUS, op.kind) && isText(op.id, 36) && UUID.test(op.id) && (op.kind !== 'other' || (isText(op.label, 20) && op.label.trim())))
        const status = { id: op.id, kind: op.kind, label: op.kind === 'other' ? op.label.trim() : null, at: Date.now() }
        this.sql.exec('UPDATE members SET status = ?, rev = ? WHERE id = ?', JSON.stringify(status), this.nextRev(), me)
        pushes.push({ type: 'status', text: statusText(status, false) })
        return
      }
    }
    throw new Refusal(400, 'bad_request')
  }

  // MARK: つながっている画面

  socket(request, me) {
    if (request.headers.get('Upgrade') !== 'websocket') throw new Refusal(426, 'upgrade')
    const [client, server] = Object.values(new WebSocketPair())
    this.ctx.acceptWebSocket(server, [me])
    server.serializeAttachment({ room: null, at: Date.now() })
    return new Response(null, { status: 101, webSocket: client })
  }

  webSocketMessage(ws, message) {
    if (typeof message !== 'string' || message.length > 200) return
    try {
      const { room } = JSON.parse(message)
      if (room === null || isText(room, 36)) ws.serializeAttachment({ room, at: Date.now() })
    } catch {}
  }

  webSocketClose(ws) { try { ws.close() } catch {} }

  dropSockets(member) { this.ctx.getWebSockets(member).forEach(ws => { try { ws.close(4001, 'replaced') } catch {} }) }

  /** 変わったことだけを伝える。中身は、受け取った側が sync で取りに来る */
  broadcast() {
    const { rev } = this.info
    for (const ws of this.ctx.getWebSockets()) try { ws.send(String(rev)) } catch {}
  }

  /** 圏外などで切れたことに気づけない接続もあるので、しばらく合図(ping)のないものは開いていないとみなす */
  isViewing(member, room) {
    return this.ctx.getWebSockets(member).some(ws => {
      const now = ws.deserializeAttachment(), ping = this.ctx.getWebSocketAutoResponseTimestamp(ws)?.getTime() ?? 0
      return now?.room === room && Date.now() - Math.max(now.at, ping) < 45_000
    })
  }

  // MARK: 通知

  async setBark(me, { key }) {
    need(key === null || (isText(key, 64) && /^[A-Za-z0-9]{10,64}$/.test(key)))
    if (key) {
      const sent = await this.bark(key, { title: '通知の準備ができました', body: 'Talkuからの知らせは、ここに届きます', url: 'talku://home' })
      if (!sent) throw new Refusal(422, 'bark_failed')
    }
    this.sql.exec('UPDATE members SET bark = ?, rev = ? WHERE id = ?', key, this.nextRev(), me)
    this.broadcast()
    return {}
  }

  async bark(key, content) {
    try {
      const r = await fetch(`${this.env.BARK}/push`, {
        method: 'POST', headers: { 'Content-Type': 'application/json; charset=utf-8' },
        // isArchive: トークの中身を、Barkの履歴に残さない
        body: JSON.stringify({ device_key: key, isArchive: '0', ...content }), signal: AbortSignal.timeout(10_000),
      })
      return r.ok
    } catch { return false }
  }

  async notify(me, pushes) {
    const sender = this.first('SELECT name, photo_hash FROM members WHERE id = ?', me)
    const partner = this.first('SELECT id, bark FROM members WHERE id != ?', me)
    const mine = this.first('SELECT bark FROM members WHERE id = ?', me)?.bark
    const icon = sender.photo_hash ? { icon: `${this.env.HOME}/a/${this.info.name}/${sender.photo_hash}` } : {}
    const jobs = [], counted = new Set(), cleared = new Set()
    const clear = (member, key, room) => {
      for (const { id } of this.rows('DELETE FROM pushed WHERE member = ? AND room = ? RETURNING id', member, room).slice(-20)) {
        if (key) jobs.push(() => this.bark(key, { id, delete: '1', body: '' }))
      }
    }
    for (const p of pushes) {
      if (p.type === 'read') {
        if (!cleared.has(p.room)) clear(me, mine, p.room)
        cleared.add(p.room)
        continue
      }
      if (p.type === 'gone') {
        clear(me, mine, p.room)
        if (partner) clear(partner.id, partner.bark, p.room)
        continue
      }
      if (!partner?.bark) continue
      if (p.type !== 'message') {
        jobs.push(() => this.bark(partner.bark, { title: p.type === 'note' ? `${sender.name}がつぶやきました` : `${sender.name}が${p.text}`, body: p.type === 'note' ? p.text : '', group: 'Talku', url: 'talku://home', ...icon }))
        continue
      }
      const room = this.first(`SELECT r.name, r.locked, coalesce(p.muted, 0) AS muted, coalesce(p.read, 0) AS read FROM rooms r
        LEFT JOIN prefs p ON p.room = r.id AND p.member = ? WHERE r.id = ? AND r.deleted = 0`, partner.id, p.room)
      if (!room || room.muted || this.isViewing(partner.id, p.room)) continue
      let id = p.id, body = p.text.length > 300 ? `${p.text.slice(0, 300)}…` : p.text
      if (room.locked) {
        // 同じidで送ると前の通知が置き換わり、件数だけが増えていく
        if (counted.has(p.room)) continue
        counted.add(p.room)
        id = p.room
        body = `${this.first('SELECT count(*) AS n FROM messages WHERE room = ? AND author = ? AND seq > ?', p.room, me, room.read).n}件のメッセージ`
      }
      this.sql.exec('INSERT OR IGNORE INTO pushed VALUES (?, ?, ?)', partner.id, p.room, id)
      jobs.push(() => this.bark(partner.bark, { id, title: 'メッセージが届きました', subtitle: `@${room.name}`, body, group: room.name, url: `talku://room/${p.room}`, ...icon }))
    }
    // 届く順が入れ替わらないように、1つずつ送る
    for (const job of jobs.slice(0, 45)) await job()
  }
}

function invitePage(code) {
  const shown = `${code.slice(0, 6)}-${code.slice(6)}`
  return new Response(`<!doctype html><html lang="ja"><meta charset="utf-8"><meta name="viewport" content="width=device-width">
<meta name="robots" content="noindex"><title>Talkuへの招待</title>
<style>:root{color-scheme:light dark}body{font:17px/1.6 system-ui,sans-serif;display:grid;place-content:center;justify-items:center;gap:20px;min-height:90vh;margin:0;padding:24px;box-sizing:border-box;text-align:center}
h1{font-size:24px;margin:0}a{background:#2f7b5f;color:#fff;text-decoration:none;font-weight:600;padding:12px 32px;border-radius:99px}
code{font:600 24px/1 ui-monospace,monospace;letter-spacing:.06em;user-select:all}</style>
<h1>Talkuへの招待</h1><a href="talku://join/${code}">Talkuで開く</a><code>${shown}</code></html>`, {
    headers: {
      'Content-Type': 'text/html; charset=utf-8', 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer',
      'Content-Security-Policy': "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'",
    },
  })
}

async function limited(limiter, key) {
  if (!(await limiter.limit({ key })).success) throw new Refusal(429, 'too_many_requests')
}

async function route(request, env) {
  const url = new URL(request.url), { method } = request
  const [, first, second, third, ...rest] = url.pathname.split('/')
  if (rest.length) throw new Refusal(404, 'not_found')
  if (method === 'GET' && first === 'i' && !third && INVITE.test(second ?? '')) return invitePage(second)

  const couple = name => env.COUPLE.get(env.COUPLE.idFromName(name))
  const forward = (name, path, init) => couple(name).fetch(new Request(`https://couple/${path}`, init))
  const ip = request.headers.get('CF-Connecting-IP') ?? 'local'

  // 通知に出る顔写真。推測できないアドレスで、Barkが取りに来る
  if (method === 'GET' && first === 'a' && NAME.test(second ?? '') && HASH.test(third ?? '')) {
    await limited(env.USE, ip)
    return forward(second, `a/${third}`)
  }
  if (third) throw new Refusal(404, 'not_found')

  if (method === 'POST' && !second && first === 'couples') {
    await limited(env.ENTER, ip)
    const { me } = await read(request)
    checkProfile(me)
    const name = random(6), admitted = await env.REGISTRY.get(env.REGISTRY.idFromName('all')).admit(name)
    if (admitted !== 'ok') throw new Refusal(507, admitted)
    return forward(name, 'couples', { method, body: JSON.stringify({ name, me }) })
  }
  if (method === 'POST' && !second && first === 'join') {
    await limited(env.ENTER, ip)
    const { invite, me } = await read(request)
    checkProfile(me)
    if (!isText(invite, 12) || !INVITE.test(invite)) throw new Refusal(404, 'no_invite')
    return forward(invite.slice(0, 6), 'join', { method, body: JSON.stringify({ pin: invite.slice(6), me }) })
  }

  const [, name, token] = request.headers.get('Authorization')?.match(/^Bearer ([2-9A-HJ-NP-Z]{6})\.([0-9a-f]{64})$/) ?? []
  if (!token || second || !['sync', 'socket', 'bark', 'invite', 'couple'].includes(first)) throw new Refusal(404, 'not_found')
  await limited(env.USE, token)
  const headers = new Headers({ 'X-Token': token })
  if (request.headers.get('Upgrade')) headers.set('Upgrade', request.headers.get('Upgrade'))
  return forward(name, first, { method, headers, body: request.body })
}

export default {
  async fetch(request, env) {
    try {
      return await route(request, env)
    } catch (error) {
      if (error instanceof Refusal) return json({ error: error.message }, error.status)
      console.error(error)
      return json({ error: 'server' }, 500)
    }
  },
}
