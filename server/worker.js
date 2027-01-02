// Talku のサーバー。カップル1組につき Couple を1つ使い、トークの保存・配信と、Barkへの通知を受け持つ
import { DurableObject } from 'cloudflare:workers'
import { TINTS } from './tints.js'

const LIMIT = {
  couples: 100, body: 1_000_000, ops: 50, text: 4000, rooms: 200, photo: 200_000, page: 500, scheduled: 100, stickers: 300, dates: 200,
  // R2を使わないあいだは Durable Object に置く。1つに1GB、無料枠の全体で5GBまでなので、その手前で止める
  file: 30_000_000, couple: { r2: 4_000_000_000, inside: 800_000_000 }, total: { r2: 9_000_000_000, inside: 4_000_000_000 },
}
// Cloudflareの大阪の拠点からはBarkにつながらない。データの置き場所は動かせないので、つながらなければ別の地域から送る
const WAYS = [null, 'wnam', 'enam']
// 半年より前の写真は小さくして、長くためられるようにする。ピン留めしたものと、もともと小さいものはそのまま
const OLD = { age: 183 * 86_400_000, size: 250_000, page: 10, types: "('image/jpeg', 'image/heic')" }
const CHUNK = 1_500_000, DAY = 86_400_000, JST = 9 * 3_600_000
const KINDS = { text: null, image: '写真を送信しました', file: 'ファイルを送信しました', voice: 'ボイスメッセージを送信しました', location: '場所を送信しました', sticker: 'スタンプを送信しました' }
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
/** 日本の日付 (2027-01-01) */
const today = (at = Date.now()) => new Date(at + JST).toISOString().slice(0, 10)
/** 次の朝9時(日本時間) */
const nextMorning = at => { const nine = Date.parse(`${today(at)}T00:00:00Z`); return nine > at ? nine : nine + DAY }
const dayNumber = day => Date.parse(`${day}T00:00:00Z`) / DAY
const isDay = value => typeof value === 'string' && /^\d{4}-\d\d-\d\d$/.test(value) && !Number.isNaN(dayNumber(value)) && new Date(dayNumber(value) * DAY).toISOString().slice(0, 10) === value
/** 毎年の繰り返し。うるう日は、ない年には2月28日にする */
const isSameDay = (day, now) => day.slice(5) === now.slice(5) || (day.slice(5) === '02-29' && now.slice(5) === '02-28' && !isDay(`${now.slice(0, 4)}-02-29`))

/** 知らせの受け取り方。人ごとに持つ */
const ALERTS = { message: true, note: true, status: true, date: true, body: true, quiet: null, sound: null }
const SOUNDS = ['silence', 'bell', 'birdsong', 'bloom', 'calypso', 'chime', 'glass', 'minuet', 'newmail', 'spell', 'tiptoes', 'update']
const alertsOf = text => ({ ...ALERTS, ...JSON.parse(text ?? 'null') })
/** おやすみ時間の中か。from と to は0時からの分で、日をまたいでもよい */
const isQuiet = ({ quiet }, at = Date.now()) => {
  if (!quiet) return false
  const now = Math.floor((at + JST) % DAY / 60_000), { from, to } = quiet
  return from <= to ? now >= from && now < to : now >= from || now < to
}
/** 音と、画面を光らせるかどうか */
const tone = (alerts, at) => isQuiet(alerts, at) ? { level: 'passive' } : alerts.sound ? { sound: alerts.sound } : {}

const statusText = ({ kind, label }, end) => kind === 'other' ? `${label}を${end ? '終えました' : '始めました'}` : STATUS[kind][end ? 1 : 0]

const BADGE = { bath: 'bath', move: 'bike', meal: 'utensils', study: 'notebook', free: 'coffee', other: 'shapes' }
const ICON = /^(room|face|status)-([a-z0-9-]{1,40})-([a-z]{1,30})\.png$/
/** 通知に出すアイコン。look は room(ルームと記念日)、face(人)、status(状況) */
const iconOf = (env, look, name, tint) => {
  const file = `${look}-${name}-${Object.hasOwn(TINTS, tint) ? tint : 'brand'}.png`
  return ICON.test(file) ? { icon: `${env.HOME}/icon/${file}` } : {}
}

/** 通知に出す中身 */
const summary = m => m.kind === 'text' ? (m.text.length > 300 ? `${m.text.slice(0, 300)}…` : m.text) : KINDS[m.kind]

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

  /** ファイルの合計。足すときに上限を超えるなら false。減らすときは負の数を渡す */
  async use(bytes, limit) {
    const now = await this.ctx.storage.get('bytes') ?? 0
    if (bytes > 0 && now + bytes > limit) return false
    await this.ctx.storage.put('bytes', Math.max(0, now + bytes))
    return true
  }
}

export class Couple extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env)
    this.sql = ctx.storage.sql
    // 存在しない名前で呼ばれただけのときは、何も書き込まない
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'))
    this.exists = this.sql.exec("SELECT 1 FROM sqlite_master WHERE name = 'members'").toArray().length > 0
    if (this.exists) this.schema()
  }

  schema() {
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS info (name TEXT NOT NULL, pin TEXT, seat TEXT, rev INTEGER NOT NULL, created INTEGER NOT NULL);
      CREATE TABLE IF NOT EXISTS members (id TEXT PRIMARY KEY, token TEXT NOT NULL, rev INTEGER NOT NULL, name TEXT NOT NULL, icon TEXT NOT NULL, tint TEXT NOT NULL,
        photo TEXT, photo_hash TEXT, bark TEXT, note TEXT, status TEXT) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS rooms (id TEXT PRIMARY KEY, rev INTEGER NOT NULL, name TEXT NOT NULL, icon TEXT NOT NULL, tint TEXT NOT NULL,
        locked INTEGER NOT NULL, created INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS prefs (room TEXT NOT NULL, member TEXT NOT NULL, rev INTEGER NOT NULL, pinned INTEGER NOT NULL DEFAULT 0, hidden INTEGER NOT NULL DEFAULT 0,
        muted INTEGER NOT NULL DEFAULT 0, read INTEGER NOT NULL DEFAULT 0, PRIMARY KEY (room, member)) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS messages (id TEXT PRIMARY KEY, room TEXT NOT NULL, author TEXT NOT NULL, seq INTEGER NOT NULL, rev INTEGER NOT NULL,
        sent INTEGER NOT NULL, text TEXT NOT NULL) WITHOUT ROWID;
      CREATE INDEX IF NOT EXISTS messages_rev ON messages (rev);
      CREATE INDEX IF NOT EXISTS messages_room ON messages (room, seq);
      CREATE TABLE IF NOT EXISTS ops (id TEXT PRIMARY KEY, at INTEGER NOT NULL) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS pushed (member TEXT NOT NULL, room TEXT NOT NULL, id TEXT NOT NULL, PRIMARY KEY (member, room, id)) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS files (key TEXT PRIMARY KEY, size INTEGER NOT NULL, type TEXT NOT NULL, place TEXT NOT NULL, at INTEGER NOT NULL, used INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS chunks (key TEXT NOT NULL, n INTEGER NOT NULL, data BLOB NOT NULL, PRIMARY KEY (key, n));
      CREATE TABLE IF NOT EXISTS stickers (id TEXT PRIMARY KEY, rev INTEGER NOT NULL, key TEXT NOT NULL, at INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS dates (id TEXT PRIMARY KEY, rev INTEGER NOT NULL, name TEXT NOT NULL, icon TEXT NOT NULL, tint TEXT NOT NULL, day TEXT NOT NULL,
        yearly INTEGER NOT NULL, deleted INTEGER NOT NULL DEFAULT 0) WITHOUT ROWID;
      CREATE TABLE IF NOT EXISTS marks (k TEXT PRIMARY KEY, v INTEGER NOT NULL) WITHOUT ROWID;`)
    // あとから足した列
    const has = new Set(this.rows("SELECT name FROM pragma_table_info('messages')").map(c => c.name))
    for (const [name, type] of Object.entries({
      kind: "TEXT NOT NULL DEFAULT 'text'", data: 'TEXT', reply: 'TEXT', edited: 'INTEGER NOT NULL DEFAULT 0', reactions: 'TEXT', pinned: 'INTEGER NOT NULL DEFAULT 0',
      later: 'TEXT', silent: 'INTEGER NOT NULL DEFAULT 0', hidden: 'INTEGER NOT NULL DEFAULT 0', due: 'INTEGER', gone: 'INTEGER NOT NULL DEFAULT 0', hid: "TEXT NOT NULL DEFAULT ''",
    })) if (!has.has(name)) this.sql.exec(`ALTER TABLE messages ADD COLUMN ${name} ${type}`)
    if (!this.rows("SELECT name FROM pragma_table_info('members')").some(c => c.name === 'alerts')) this.sql.exec('ALTER TABLE members ADD COLUMN alerts TEXT')
    if (!this.rows("SELECT name FROM pragma_table_info('files')").some(c => c.name === 'small')) this.sql.exec('ALTER TABLE files ADD COLUMN small INTEGER NOT NULL DEFAULT 0')
    this.sql.exec('CREATE INDEX IF NOT EXISTS messages_due ON messages (due) WHERE due IS NOT NULL')
    this.sql.exec('CREATE INDEX IF NOT EXISTS messages_pinned ON messages (pinned) WHERE pinned = 1')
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
      this.schema()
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
    return this.end()
  }

  /** 自分だけが抜ける。トークは相手に残り、相手に招待してもらえば同じ席に戻れる。2人とも抜けたら、全部消す */
  async leave(me) {
    if (!this.first("SELECT 1 FROM members WHERE id != ? AND token != ''", me)) return this.end()
    const dropped = []
    this.ctx.storage.transactionSync(() => {
      // 送信予約は相手に見えていないので、残さない
      for (const m of this.rows('SELECT id, data FROM messages WHERE due IS NOT NULL AND author = ?', me)) {
        this.sql.exec("UPDATE messages SET gone = 1, due = NULL, text = '', data = NULL, rev = ? WHERE id = ?", this.nextRev(), m.id)
        this.forget(m, dropped)
      }
      this.sql.exec("UPDATE members SET token = '', bark = NULL, note = NULL, status = NULL, rev = ? WHERE id = ?", this.nextRev(), me)
      this.sql.exec('DELETE FROM pushed WHERE member = ?', me)
      // 抜ける人が出していた、相手あての招待
      this.sql.exec('UPDATE info SET pin = NULL, seat = NULL WHERE seat != ?', me)
    })
    this.dropSockets(me)
    this.broadcast()
    await this.dropFiles(dropped)
    await this.schedule()
    return {}
  }

  /** この組のものを、全部消す */
  async end() {
    const { name } = this.info
    this.ctx.getWebSockets().forEach(ws => ws.close(4001, 'closed'))
    await this.dropFiles(this.rows('SELECT key FROM files').map(f => f.key))
    this.exists = false
    await this.ctx.storage.deleteAlarm()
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
    if (first === 'files' && UUID.test(second ?? '')) return method === 'PUT' ? json(await (request.headers.has('X-Small') ? this.shrinkFile(second, request) : this.putFile(second, request))) : this.getFile(second)
    if (method === 'GET' && first === 'old') return json({ keys: this.oldPhotos().slice(0, OLD.page) })
    if (method === 'POST' && first === 'old') return json(this.keepOld(await read(request)))
    if (method === 'GET' && first === 'socket') return this.socket(request, me)
    if (method === 'GET' && first === 'usage') return json(this.usage())
    if (method === 'POST' && first === 'bark') return json(await this.setBark(me, await read(request)))
    if (method === 'POST' && first === 'invite') return json(this.invite(me))
    if (method === 'POST' && first === 'leave') return json(await this.leave(me))
    if (method === 'DELETE' && first === 'couple') return json(await this.cancel())
    throw new Refusal(404, 'not_found')
  }

  /** 使っている容量 */
  usage() {
    const place = this.env.FILES ? 'r2' : 'inside', { n, size } = this.first('SELECT count(*) AS n, coalesce(sum(size), 0) AS size FROM files')
    return { files: size, count: n, limit: LIMIT.couple[place], messages: this.first('SELECT count(*) AS n FROM messages WHERE gone = 0').n }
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
    const before = this.info.rev, pushes = [], refused = [], dropped = []
    for (const op of ops) {
      need(op && isText(op.op, 36) && UUID.test(op.op))
      // 返事が届かずに送り直されたものは、もう一度行わない
      if (this.first('SELECT 1 FROM ops WHERE id = ?', op.op)) continue
      const photo = op.t === 'profile' ? await this.photoHash(op.photo) : null
      try {
        this.ctx.storage.transactionSync(() => {
          this.apply(me, op, pushes, photo, dropped)
          this.sql.exec('INSERT OR IGNORE INTO ops VALUES (?, ?)', op.op, Date.now())
        })
      } catch (error) {
        if (!(error instanceof Refusal)) throw error
        refused.push(op.op)
      }
    }
    if (ops.length) this.sql.exec('DELETE FROM ops WHERE at < ?', Date.now() - 30 * 86_400_000)
    if (this.info.rev !== before) this.broadcast(me)
    if (ops.length) await this.schedule()
    if (dropped.length) await this.dropFiles(dropped)
    if (pushes.length) this.ctx.waitUntil(this.notify(me, pushes))
    return { ...this.changes(me, since), refused }
  }

  changes(me, since) {
    const { rev, pin, name, seat } = this.info
    const rows = this.rows('SELECT * FROM messages WHERE rev > ? ORDER BY rev LIMIT ?', since, LIMIT.page + 1)
    const more = rows.length > LIMIT.page
    if (more) rows.pop()
    const upto = more ? rows.at(-1).rev : rev
    // 送信予約は、送られるまで相手に見せない
    const messages = rows.filter(m => m.due === null || m.author === me).map(({ rev, hid, ...m }) => ({
      ...m, data: JSON.parse(m.data), reactions: JSON.parse(m.reactions) ?? {}, edited: !!m.edited, pinned: !!m.pinned, silent: !!m.silent, hidden: !!m.hidden,
      gone: !!m.gone || hid.includes(me),
    }))
    return {
      rev: upto, more, messages,
      stickers: this.rows('SELECT id, key, at, deleted FROM stickers WHERE rev > ? AND rev <= ?', since, upto).map(x => ({ ...x, deleted: !!x.deleted })),
      dates: this.rows('SELECT id, name, icon, tint, day, yearly, deleted FROM dates WHERE rev > ? AND rev <= ?', since, upto).map(x => ({ ...x, yearly: !!x.yearly, deleted: !!x.deleted })),
      invite: pin && seat !== me ? name + pin : null,
      members: this.rows(`SELECT id, name, icon, tint, photo_hash AS photo, note, status, alerts, bark IS NOT NULL AS notifies, token = '' AS gone FROM members WHERE rev > ? AND rev <= ?`, since, upto)
        .map(({ alerts, ...m }) => ({ ...m, note: JSON.parse(m.note), status: JSON.parse(m.status), notifies: !!m.notifies, gone: !!m.gone, ...m.id === me && { alerts: alertsOf(alerts) } })),
      rooms: this.rows('SELECT id, name, icon, tint, locked, created, deleted FROM rooms WHERE rev > ? AND rev <= ?', since, upto)
        .map(r => ({ ...r, locked: !!r.locked, deleted: !!r.deleted })),
      prefs: this.rows('SELECT room, pinned, hidden, muted, read FROM prefs WHERE member = ? AND rev > ? AND rev <= ?', me, since, upto)
        .map(p => ({ ...p, pinned: !!p.pinned, hidden: !!p.hidden, muted: !!p.muted })),
      reads: this.rows('SELECT room, read FROM prefs WHERE member != ? AND rev > ? AND rev <= ?', me, since, upto),
    }
  }

  /** 送るものの中身。種類ごとに、決まった欄だけを残す */
  content(op) {
    const kind = op.kind ?? 'text', d = op.data ?? {}
    need(Object.hasOwn(KINDS, kind))
    if (kind === 'text') {
      need(isText(op.text, LIMIT.text) && op.text.trim())
      const data = {}
      // 文の中の「@ルーム名」が、どのルームのことか
      if (d.mentions != null) {
        need(Array.isArray(d.mentions) && d.mentions.length <= 10 && d.mentions.every(x => x && isText(x.room, 36) && x.room && isText(x.name, 30) && x.name))
        if (d.mentions.length) data.mentions = d.mentions.map(({ room, name }) => ({ room, name }))
      }
      // ほかのルームから「@」で一緒に送られたもの。元のルーム
      if (d.from != null) { need(isText(d.from, 36) && d.from); data.from = d.from }
      return { kind, text: op.text, data: Object.keys(data).length ? data : null }
    }
    const number = (value, max) => { need(typeof value === 'number' && Number.isFinite(value) && Math.abs(value) <= max); return value }
    if (kind === 'location') return { kind, text: '', data: { lat: number(d.lat, 90), lng: number(d.lng, 180), name: isText(d.name, 200) ? d.name : null } }
    if (kind === 'sticker' && d.icon) {
      need(isText(d.icon, 40) && isText(d.tint, 30))
      return { kind, text: '', data: { icon: d.icon, tint: d.tint } }
    }
    const file = isText(d.key, 36) && this.first('SELECT key FROM files WHERE key = ?', d.key)
    if (!file) throw new Refusal(404, 'no_file')
    const data = { key: d.key }
    if (kind === 'image' || kind === 'sticker') Object.assign(data, { width: number(d.width, 20_000), height: number(d.height, 20_000) })
    // 一度に選んで送った写真のまとまり
    if (kind === 'image' && d.group != null) { need(isText(d.group, 36) && UUID.test(d.group)); data.group = d.group }
    if (kind === 'voice') data.seconds = number(d.seconds, 7200)
    if (kind === 'file') {
      need(isText(d.name, 200) && d.name)
      Object.assign(data, { name: d.name, size: number(d.size, LIMIT.file) })
    }
    return { kind, text: '', data }
  }

  /** 送り手が取り消せるか。24時間以内で、そのあと相手が何も送らず、反応もしていないとき */
  canUnsend(me, m) {
    if (m.author !== me) return false
    if (m.due !== null) return true
    const reactions = JSON.parse(m.reactions) ?? {}
    return Date.now() - m.sent < DAY && !m.later && !Object.keys(reactions).some(id => id !== me)
      && !this.first('SELECT 1 FROM messages WHERE room = ? AND author != ? AND seq > ? AND gone = 0 AND due IS NULL LIMIT 1', m.room, me, m.seq)
  }

  apply(me, op, pushes, photo, dropped) {
    const message = id => {
      const found = isText(id, 36) && this.first('SELECT * FROM messages WHERE id = ? AND gone = 0', id)
      // 相手の送信予約は、ないものとして扱う
      if (!found || (found.due !== null && found.author !== me)) throw new Refusal(404, 'no_message')
      return found
    }
    const change = (id, column, value) => this.sql.exec(`UPDATE messages SET ${column} = ?, rev = ? WHERE id = ?`, value, this.nextRev(), id)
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
        need(isText(op.id, 36) && UUID.test(op.id) && (op.reply == null || isText(op.reply, 36)))
        const { locked } = room(op.room)
        if (this.first('SELECT 1 FROM messages WHERE id = ?', op.id)) return
        const { kind, text, data } = this.content(op), now = Date.now(), due = op.due ?? null
        if (due !== null) {
          need(Number.isInteger(due) && due < now + 366 * DAY)
          if (this.first('SELECT count(*) AS n FROM messages WHERE due IS NOT NULL').n >= LIMIT.scheduled) throw new Refusal(507, 'full')
        }
        const rev = this.nextRev()
        this.sql.exec(`INSERT INTO messages (id, room, author, seq, rev, sent, text, kind, data, reply, silent, hidden, due) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
          op.id, op.room, me, rev, rev, now, text, kind, data && JSON.stringify(data), op.reply ?? null, op.silent ? 1 : 0, op.hidden && !locked ? 1 : 0, due)
        if (data?.key) this.sql.exec('UPDATE files SET used = 1 WHERE key = ?', data.key)
        // 返信したら「あとで返信」は終わり
        if (op.reply) this.sql.exec('UPDATE messages SET later = NULL, rev = ? WHERE id = ? AND later = ?', this.nextRev(), op.reply, me)
        if (due === null) pushes.push({ type: 'message', id: op.id })
        return
      }
      case 'edit': {
        const m = message(op.id)
        need(m.author === me && m.kind === 'text' && isText(op.text, LIMIT.text) && op.text.trim())
        if (m.text === op.text) return
        this.sql.exec('UPDATE messages SET text = ?, edited = ?, rev = ? WHERE id = ?', op.text, m.due === null ? 1 : 0, this.nextRev(), op.id)
        return
      }
      case 'due': {
        // 予約の時刻を変える。今すぐ送るときは、今より前の時刻にする
        const m = message(op.id)
        need(m.due !== null && Number.isInteger(op.due) && op.due < Date.now() + 366 * DAY)
        change(op.id, 'due', op.due)
        return
      }
      case 'react': {
        const m = message(op.id), all = JSON.parse(m.reactions) ?? {}
        need(m.due === null && (op.emoji == null || isText(op.emoji, 32)))
        if (op.emoji) all[me] = op.emoji; else delete all[me]
        change(op.id, 'reactions', JSON.stringify(all))
        return
      }
      case 'pin': {
        need(typeof op.value === 'boolean' && message(op.id).due === null)
        change(op.id, 'pinned', op.value ? 1 : 0)
        return
      }
      case 'later': {
        need(typeof op.value === 'boolean' && message(op.id).author !== me)
        change(op.id, 'later', op.value ? me : null)
        return
      }
      case 'hide': {
        const m = message(op.id)
        if (!m.hid.includes(me)) change(op.id, 'hid', m.hid + me)
        return
      }
      case 'unsend': {
        const m = message(op.id)
        if (!this.canUnsend(me, m)) throw new Refusal(409, 'too_late')
        this.sql.exec("UPDATE messages SET gone = 1, due = NULL, text = '', data = NULL, reactions = NULL, pinned = 0, rev = ? WHERE id = ?", this.nextRev(), op.id)
        this.forget(m, dropped)
        pushes.push({ type: 'unsent', room: m.room, id: op.id })
        return
      }
      case 'sticker': {
        need(isText(op.id, 36) && UUID.test(op.id) && isText(op.key, 36))
        if (!this.first('SELECT 1 FROM files WHERE key = ?', op.key)) throw new Refusal(404, 'no_file')
        if (this.first('SELECT count(*) AS n FROM stickers WHERE deleted = 0').n >= LIMIT.stickers) throw new Refusal(507, 'full')
        this.sql.exec('INSERT OR IGNORE INTO stickers (id, rev, key, at) VALUES (?, ?, ?, ?)', op.id, this.nextRev(), op.key, Date.now())
        this.sql.exec('UPDATE files SET used = 1 WHERE key = ?', op.key)
        return
      }
      case 'sticker.delete':
        // もう送ったスタンプは見えたままにするので、画像は残す
        this.sql.exec('UPDATE stickers SET deleted = 1, rev = ? WHERE id = ?', this.nextRev(), op.id)
        return
      case 'date': {
        need(isText(op.id, 36) && op.id && isText(op.name, 30) && op.name.trim() && isText(op.icon, 40) && isText(op.tint, 30) && isDay(op.day) && typeof op.yearly === 'boolean')
        if (this.first('SELECT count(*) AS n FROM dates WHERE deleted = 0').n >= LIMIT.dates) throw new Refusal(507, 'full')
        this.sql.exec(`INSERT INTO dates (id, rev, name, icon, tint, day, yearly) VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (id) DO UPDATE SET
          rev = excluded.rev, name = excluded.name, icon = excluded.icon, tint = excluded.tint, day = excluded.day, yearly = excluded.yearly, deleted = 0`,
          op.id, this.nextRev(), op.name.trim(), op.icon, op.tint, op.day, op.yearly ? 1 : 0)
        return
      }
      case 'date.delete':
        this.sql.exec('UPDATE dates SET deleted = 1, rev = ? WHERE id = ?', this.nextRev(), op.id)
        return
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
        for (const m of this.rows('SELECT id, data FROM messages WHERE room = ? AND data IS NOT NULL', op.room)) this.forget(m, dropped)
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
      case 'alerts': {
        const { quiet } = op, isMinute = n => Number.isInteger(n) && n >= 0 && n < 1440
        need(['message', 'note', 'status', 'date', 'body'].every(key => typeof op[key] === 'boolean') && (op.sound == null || SOUNDS.includes(op.sound)))
        need(quiet == null || (isMinute(quiet.from) && isMinute(quiet.to) && quiet.from !== quiet.to))
        this.sql.exec('UPDATE members SET alerts = ?, rev = ? WHERE id = ?', JSON.stringify({
          message: op.message, note: op.note, status: op.status, date: op.date, body: op.body, sound: op.sound ?? null, quiet: quiet ? { from: quiet.from, to: quiet.to } : null,
        }), this.nextRev(), me)
        return
      }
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
          pushes.push({ type: 'status', kind: now.kind, text: statusText(now, true) })
          return
        }
        need(Object.hasOwn(STATUS, op.kind) && isText(op.id, 36) && UUID.test(op.id) && (op.kind !== 'other' || (isText(op.label, 20) && op.label.trim())))
        const status = { id: op.id, kind: op.kind, label: op.kind === 'other' ? op.label.trim() : null, at: Date.now() }
        this.sql.exec('UPDATE members SET status = ?, rev = ? WHERE id = ?', JSON.stringify(status), this.nextRev(), me)
        pushes.push({ type: 'status', kind: status.kind, text: statusText(status, false) })
        return
      }
    }
    throw new Refusal(400, 'bad_request')
  }

  // MARK: ファイル

  /** メッセージと一緒に消すファイルを集める。スタンプの画像は、ほかでも使うので残す */
  forget(m, dropped) {
    const key = JSON.parse(m.data)?.key
    if (key && !this.first('SELECT 1 FROM stickers WHERE key = ?', key) && !this.first('SELECT 1 FROM messages WHERE id != ? AND gone = 0 AND data LIKE ? LIMIT 1', m.id, `%${key}%`)) dropped.push(key)
  }

  get registry() { return this.env.REGISTRY.get(this.env.REGISTRY.idFromName('all')) }

  async putFile(key, request) {
    const size = Number(request.headers.get('X-Size')), type = request.headers.get('Content-Type') ?? 'application/octet-stream', place = this.env.FILES ? 'r2' : 'inside'
    if (!Number.isInteger(size) || size <= 0 || size > LIMIT.file || !isText(type, 100)) throw new Refusal(413, 'too_large')
    // 送り直し。もうそろっている
    if (this.first('SELECT 1 FROM files WHERE key = ?', key)) { for await (const _ of request.body ?? []) {} return {} }
    if (this.first('SELECT coalesce(sum(size), 0) AS n FROM files').n + size > LIMIT.couple[place] || !await this.registry.use(size, LIMIT.total[place])) throw new Refusal(507, 'full')
    let got = 0
    try {
      if (place === 'r2') {
        const fixed = new FixedLengthStream(size)
        await Promise.all([request.body.pipeTo(fixed.writable), this.env.FILES.put(`${this.info.name}/${key}`, fixed.readable)])
        got = size
      } else {
        let rest = new Uint8Array(0), n = 0
        const write = data => this.sql.exec('INSERT OR REPLACE INTO chunks VALUES (?, ?, ?)', key, n++, data)
        for await (const part of request.body) {
          got += part.byteLength
          if (got > size) break
          const joined = new Uint8Array(rest.length + part.byteLength)
          joined.set(rest); joined.set(part, rest.length)
          rest = joined
          while (rest.length >= CHUNK) { write(rest.slice(0, CHUNK)); rest = rest.slice(CHUNK) }
        }
        if (rest.length) write(rest)
      }
      need(got === size)
    } catch (error) {
      this.sql.exec('DELETE FROM chunks WHERE key = ?', key)
      await this.registry.use(-size)
      throw error
    }
    this.sql.exec('INSERT OR REPLACE INTO files (key, size, type, place, at) VALUES (?, ?, ?, ?, ?)', key, size, type, place, Date.now())
    await this.schedule()
    return {}
  }

  // MARK: 昔の写真を小さくする

  /** 小さくしてよい写真。縮めるのはアプリで、ここは順番を決めるだけ */
  oldPhotos() {
    const kept = new Set(this.rows("SELECT data FROM messages WHERE pinned = 1 AND kind = 'image'").map(m => JSON.parse(m.data)?.key))
    return this.rows(`SELECT key FROM files WHERE small = 0 AND used = 1 AND at < ? AND size > ? AND type IN ${OLD.types} ORDER BY at`, Date.now() - Number(this.env.OLD_AGE ?? OLD.age), OLD.size)
      .map(f => f.key).filter(key => !kept.has(key))
  }

  /** 縮めても軽くならなかったもの。次からは選ばない */
  keepOld({ key }) {
    need(isText(key, 36))
    if (this.oldPhotos().includes(key)) this.sql.exec('UPDATE files SET small = 1 WHERE key = ?', key)
    return {}
  }

  /** 縮めた写真に置き換える。全部届いてから入れ替えるので、途中で切れても元の写真は残る */
  async shrinkFile(key, request) {
    const size = Number(request.headers.get('X-Size')), type = request.headers.get('Content-Type'), old = this.first('SELECT size, place FROM files WHERE key = ?', key)
    if (!this.oldPhotos().includes(key) || !['image/jpeg', 'image/heic'].includes(type) || !Number.isInteger(size) || size <= 0 || size >= old.size) {
      // 途中で受け取るのをやめると、接続ごと切れることがある
      for await (const _ of request.body ?? []) {}
      throw new Refusal(409, 'not_old')
    }
    const data = new Uint8Array(await request.arrayBuffer())
    need(data.length === size)
    // 待っているあいだに、ピン留めされたり、もう一人の端末が先に済ませたりしていないか
    if (!this.oldPhotos().includes(key)) throw new Refusal(409, 'not_old')
    if (old.place === 'r2') await this.env.FILES.put(`${this.info.name}/${key}`, data)
    const isDone = this.ctx.storage.transactionSync(() => {
      if (!this.first('UPDATE files SET size = ?, type = ?, small = 1 WHERE key = ? AND small = 0 RETURNING key', size, type, key)) return false
      if (old.place === 'r2') return true
      this.sql.exec('DELETE FROM chunks WHERE key = ?', key)
      for (let n = 0; n * CHUNK < size; n++) this.sql.exec('INSERT INTO chunks VALUES (?, ?, ?)', key, n, data.slice(n * CHUNK, (n + 1) * CHUNK))
      return true
    })
    if (isDone) await this.registry.use(size - old.size)
    return {}
  }

  async getFile(key) {
    const file = this.first('SELECT * FROM files WHERE key = ?', key)
    if (!file) throw new Refusal(404, 'not_found')
    const headers = { 'Content-Type': file.type, 'Content-Length': String(file.size), 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff', 'Content-Disposition': 'attachment' }
    if (file.place === 'r2') {
      const object = await this.env.FILES?.get(`${this.info.name}/${key}`)
      if (!object) throw new Refusal(404, 'not_found')
      return new Response(object.body, { headers })
    }
    let n = 0
    return new Response(new ReadableStream({
      pull: controller => {
        const row = this.first('SELECT data FROM chunks WHERE key = ? AND n = ?', key, n++)
        if (row) controller.enqueue(new Uint8Array(row.data)); else controller.close()
      },
    }), { headers })
  }

  async dropFiles(keys) {
    let bytes = 0
    for (const key of keys) {
      const file = this.first('DELETE FROM files WHERE key = ? RETURNING size, place', key)
      if (!file) continue
      bytes += file.size
      this.sql.exec('DELETE FROM chunks WHERE key = ?', key)
      if (file.place === 'r2') await this.env.FILES?.delete(`${this.info.name}/${key}`)
    }
    if (bytes) await this.registry.use(-bytes)
  }

  // MARK: 決まった時刻に行うこと

  /** 次に起きる時刻を決める。いちばん早い送信予約か、朝9時(記念日の知らせと片付け) */
  async schedule() {
    const due = this.first('SELECT min(due) AS at FROM messages WHERE due IS NOT NULL').at
    let morning = this.first("SELECT v FROM marks WHERE k = 'morning'")?.v
    if (this.first('SELECT 1 FROM dates WHERE deleted = 0 LIMIT 1') || this.first('SELECT 1 FROM files WHERE used = 0 LIMIT 1')) {
      if (!morning) this.sql.exec("INSERT OR REPLACE INTO marks VALUES ('morning', ?)", morning = nextMorning(Date.now()))
    } else if (morning) {
      this.sql.exec("DELETE FROM marks WHERE k = 'morning'")
      morning = null
    }
    const at = Math.min(due ?? Infinity, morning ?? Infinity), now = await this.ctx.storage.getAlarm()
    if (at === Infinity) { if (now !== null) await this.ctx.storage.deleteAlarm() } else if (now !== at) await this.ctx.storage.setAlarm(Math.max(at, Date.now() + 1))
  }

  async alarm() {
    if (!this.exists) return
    const now = Date.now(), pushes = { 1: [], 2: [] }
    for (const m of this.rows('SELECT * FROM messages WHERE due <= ? ORDER BY due', now)) {
      const rev = this.nextRev()
      this.sql.exec('UPDATE messages SET due = NULL, seq = ?, rev = ?, sent = ? WHERE id = ?', rev, rev, now, m.id)
      pushes[m.author].push({ type: 'message', id: m.id })
      // 「@」で一緒に送った分は、元のルームの1通だけで知らせる
      if (!JSON.parse(m.data)?.from) pushes[m.author].push({ type: 'sent', id: m.id })
    }
    const isSent = pushes[1].length + pushes[2].length > 0
    if (isSent) this.broadcast()

    const morning = this.first("SELECT v FROM marks WHERE k = 'morning'")?.v
    let notices = []
    if (morning && morning <= now) {
      this.sql.exec("DELETE FROM marks WHERE k = 'morning'")
      notices = this.notices(today(now))
      await this.dropFiles(this.rows('SELECT key FROM files WHERE used = 0 AND at < ?', now - 2 * DAY).map(f => f.key))
    }
    await this.schedule()
    for (const me of ['1', '2']) if (pushes[me].length) await this.notify(me, pushes[me])
    for (const { bark, alerts } of this.rows('SELECT bark, alerts FROM members WHERE bark IS NOT NULL')) {
      if (!alertsOf(alerts).date) continue
      for (const { title, icon, tint } of notices) await this.bark(bark, { title, body: '', group: 'Talku', url: 'talku://dates', ...iconOf(this.env, 'room', icon, tint), ...tone(alertsOf(alerts)) })
    }
  }

  /** その日の記念日。id が start のものは付き合った日で、100日ごと、1ヶ月ごと、1年ごとの節目も知らせる */
  notices(now) {
    const found = []
    for (const d of this.rows('SELECT * FROM dates WHERE deleted = 0 ORDER BY day')) {
      const add = title => found.push({ title, icon: d.icon, tint: d.tint })
      if (d.id === 'start') {
        const days = dayNumber(now) - dayNumber(d.day) + 1, years = Number(now.slice(0, 4)) - Number(d.day.slice(0, 4))
        if (years > 0 && isSameDay(d.day, now)) add(`今日で${years}周年です`)
        const [y, m, day] = now.split('-').map(Number), [fromY, fromM, fromDay] = d.day.split('-').map(Number), months = (y - fromY) * 12 + m - fromM
        // 31日のない月では、その月の最後の日にする
        if (months > 0 && months % 12 && day === Math.min(fromDay, new Date(Date.UTC(y, m, 0)).getUTCDate())) {
          add(`今日で${months > 12 ? `${Math.floor(months / 12)}年` : ''}${months % 12}ヶ月です`)
        }
        if (days > 0 && days % 100 === 0) add(`今日で${days}日目です`)
      } else if (d.day === now || (d.yearly && d.day < now && isSameDay(d.day, now))) add(`今日は「${d.name}」です`)
    }
    return found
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
      const { room, typing } = JSON.parse(message)
      if (room === null || isText(room, 36)) ws.serializeAttachment({ room, at: Date.now() })
      // 入力中かどうかは、残さずに相手へそのまま渡す
      if (isText(typing, 36)) {
        const [me] = this.ctx.getTags(ws), text = JSON.stringify({ typing, isOn: JSON.parse(message).isOn === true })
        for (const other of this.ctx.getWebSockets(me === '1' ? '2' : '1')) try { other.send(text) } catch {}
      }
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
      if (sent !== 'ok') throw new Refusal(422, sent === 'down' ? 'bark_down' : 'bark_failed')
    }
    this.sql.exec('UPDATE members SET bark = ?, rev = ? WHERE id = ?', key, this.nextRev(), me)
    this.broadcast()
    return {}
  }

  /** 届けば ok、Barkに断られたら refused、どこからもつながらなければ down */
  async bark(key, content) {
    // isArchive: トークの中身を、Barkの履歴に残さない
    const body = JSON.stringify({ device_key: key, isArchive: '0', ...content })
    // 前につながった道から試す
    const last = this.ctx.storage.kv.get('way') ?? 0
    for (const way of [last, ...WAYS.keys().filter(w => w !== last)]) {
      const place = WAYS[way]
      const r = await (place ? this.env.RELAY.get(this.env.RELAY.idFromName(place), { locationHint: place }).push(body) : push(this.env, body)).catch(() => null)
      if (!r || r.status >= 500) { console.warn('bark', place ?? 'direct', r?.status ?? 'unreachable'); continue }
      if (way !== last) this.ctx.storage.kv.put('way', way)
      // キーは記録しない
      if (r.status !== 200) console.warn('bark', r.status, r.text.replaceAll(key, '…').slice(0, 200))
      return r.status === 200 ? 'ok' : 'refused'
    }
    return 'down'
  }

  async notify(me, pushes) {
    const sender = this.first('SELECT name, icon, tint, photo_hash FROM members WHERE id = ?', me)
    const partner = this.first('SELECT id, bark, alerts FROM members WHERE id != ?', me)
    const self = this.first('SELECT bark, alerts FROM members WHERE id = ?', me), mine = self?.bark
    const alerts = alertsOf(partner?.alerts), myAlerts = alertsOf(self?.alerts)
    const face = () => sender.photo_hash ? { icon: `${this.env.HOME}/a/${this.info.name}/${sender.photo_hash}` } : iconOf(this.env, 'face', sender.icon, sender.tint)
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
      if (p.type === 'sent') {
        // 自分の送信予約が送られた知らせ
        const m = this.first('SELECT m.*, r.name AS title, r.icon, r.tint, r.locked FROM messages m JOIN rooms r ON r.id = m.room WHERE m.id = ?', p.id)
        if (m && mine && !this.isViewing(me, m.room)) jobs.push(() => this.bark(mine, {
          title: '送信予約されたメッセージが送信されました', subtitle: `@${m.title}`, body: m.locked || m.hidden || !myAlerts.body ? '' : summary(m), group: m.title, url: `talku://room/${m.room}`, ...iconOf(this.env, 'room', m.icon, m.tint), ...tone(myAlerts),
        }))
        continue
      }
      if (p.type === 'unsent') {
        if (partner && this.first('DELETE FROM pushed WHERE member = ? AND room = ? AND id = ? RETURNING id', partner.id, p.room, p.id) && partner.bark) {
          jobs.push(() => this.bark(partner.bark, { id: p.id, delete: '1', body: '' }))
        }
        continue
      }
      if (!partner?.bark || !alerts[p.type]) continue
      if (p.type !== 'message') {
        jobs.push(() => this.bark(partner.bark, { title: p.type === 'note' ? `${sender.name}がつぶやきました` : `${sender.name}が${p.text}`, body: p.type === 'note' && alerts.body ? p.text : '', group: 'Talku', url: 'talku://home', ...(p.type === 'note' ? face() : iconOf(this.env, 'status', BADGE[p.kind], 'brand')), ...tone(alerts) }))
        continue
      }
      const m = this.first('SELECT * FROM messages WHERE id = ? AND gone = 0', p.id)
      if (!m || m.silent) continue
      const room = this.first(`SELECT r.name, r.icon, r.tint, r.locked, coalesce(p.muted, 0) AS muted, coalesce(p.read, 0) AS read FROM rooms r
        LEFT JOIN prefs p ON p.room = r.id AND p.member = ? WHERE r.id = ? AND r.deleted = 0`, partner.id, m.room)
      if (!room || room.muted || this.isViewing(partner.id, m.room)) continue
      let id = m.id, body = summary(m)
      if (room.locked || m.hidden || !alerts.body) {
        // 同じidで送ると前の通知が置き換わり、件数だけが増えていく
        if (counted.has(m.room)) continue
        counted.add(m.room)
        id = m.room
        body = `${this.first('SELECT count(*) AS n FROM messages WHERE room = ? AND author = ? AND seq > ? AND gone = 0 AND due IS NULL', m.room, me, room.read).n}件のメッセージ`
      } else if (m.kind === 'image' && JSON.parse(m.data).group) {
        // まとめて送った写真は、1つの通知の枚数を増やしていく
        id = JSON.parse(m.data).group
        if (counted.has(id)) continue
        counted.add(id)
        const { n } = this.first('SELECT count(*) AS n FROM messages WHERE room = ? AND author = ? AND gone = 0 AND due IS NULL AND data LIKE ?', m.room, me, `%"group":"${id}"%`)
        if (n > 1) body = `写真を${n}枚送信しました`
      }
      this.sql.exec('INSERT OR IGNORE INTO pushed VALUES (?, ?, ?)', partner.id, m.room, id)
      jobs.push(() => this.bark(partner.bark, { id, title: 'メッセージが届きました', subtitle: `@${room.name}`, body, group: room.name, url: `talku://room/${m.room}`, ...iconOf(this.env, 'room', room.icon, room.tint), ...tone(alerts) }))
    }
    // 届く順が入れ替わらないように、1つずつ送る
    for (const job of jobs.slice(0, 45)) await job()
  }
}

async function push(env, body) {
  const r = await fetch(`${env.BARK}/push`, { method: 'POST', headers: { 'Content-Type': 'application/json; charset=utf-8' }, body, signal: AbortSignal.timeout(4000) })
  return { status: r.status, text: await r.text() }
}

/** 別の地域からBarkへ送るだけで、何も保存しない */
export class Relay extends DurableObject {
  push(body) { return push(this.env, body) }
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

/** 絵は「地の色から絵の色まで」の16段階で置いてあるので、色の表だけを書きかえて返す */
async function notifyIcon(file, env) {
  const [, look, name, tint] = ICON.exec(file ?? '') ?? []
  if (!look || !Object.hasOwn(TINTS, tint)) throw new Refusal(404, 'not_found')
  const found = await env.ASSETS.fetch(`https://assets/${look}/${name}.png`)
  if (found.status !== 200) throw new Refusal(404, 'not_found')
  const png = new Uint8Array(await found.arrayBuffer()), color = [16, 8, 0].map(shift => TINTS[tint] >> shift & 255)
  const paper = look === 'status' ? color : color.map(v => 255 + (v - 255) * (look === 'face' ? 0.2 : 0.16)), ink = look === 'status' ? [255, 255, 255] : color
  // 先頭の印8 + IHDR 25 + 長さ4 のあとに、PLTE の名前4、色48、確かめの値4 が並ぶ
  for (let i = 0; i < 48; i++) png[41 + i] = Math.round(paper[i % 3] + (ink[i % 3] - paper[i % 3]) * Math.floor(i / 3) / 15)
  let crc = ~0
  for (const byte of png.subarray(37, 89)) {
    crc ^= byte
    for (let n = 0; n < 8; n++) crc = crc >>> 1 ^ (crc & 1 ? 0xedb88320 : 0)
  }
  new DataView(png.buffer).setUint32(89, ~crc >>> 0)
  return new Response(png, { headers: { 'Content-Type': 'image/png', 'Cache-Control': 'public, max-age=2592000', 'X-Content-Type-Options': 'nosniff' } })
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

  if (method === 'GET' && first === 'icon' && !third) {
    await limited(env.USE, ip)
    return notifyIcon(second, env)
  }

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
  const isFile = first === 'files' && UUID.test(second ?? '') && ['GET', 'PUT'].includes(method)
  if (!token || third || (second && !isFile) || !['sync', 'socket', 'bark', 'invite', 'couple', 'leave', 'files', 'usage', 'old'].includes(first)) throw new Refusal(404, 'not_found')
  await limited(env.USE, token)
  const headers = new Headers({ 'X-Token': token })
  if (request.headers.get('Upgrade')) headers.set('Upgrade', request.headers.get('Upgrade'))
  if (isFile) {
    headers.set('Content-Type', request.headers.get('Content-Type') ?? 'application/octet-stream')
    headers.set('X-Size', request.headers.get('Content-Length') ?? '')
    if (request.headers.has('X-Small')) headers.set('X-Small', '1')
  }
  return forward(name, isFile ? `files/${second}` : first, { method, headers, body: request.body })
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
