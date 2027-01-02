// 日付の計算だけを確かめる: node unit.mjs
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'

const source = readFileSync(new URL('worker.js', import.meta.url), 'utf8')
const helpers = source.slice(source.indexOf('const CHUNK'), source.indexOf('const statusText'))
const body = source.slice(source.indexOf('  notices(now) {') + 2, source.indexOf('  // MARK: つながっている画面'))
const { nextMorning, notices, isQuiet } = new Function(`${helpers}\nconst STATUS = {}\nreturn { nextMorning, isQuiet, notices: function ${body.trim()} }`.replace(/const STATUS = \{\n[\s\S]*?\n\}\n/, ''))()
const on = (now, ...dates) => notices.call({ rows: () => dates }, now).map(n => n.title)
const start = { id: 'start', name: '', day: '2026-02-14' }

assert.deepEqual(on('2026-05-24', start), ['今日で100日目です'])
assert.deepEqual(on('2026-05-25', start), [])
assert.deepEqual(on('2027-02-14', start), ['今日で1周年です'])
assert.deepEqual(on('2026-02-14', start), [])
assert.deepEqual([on('2026-03-14', start), on('2027-01-14', start), on('2027-05-14', start), on('2028-02-14', start)],
  [['今日で1ヶ月です'], ['今日で11ヶ月です'], ['今日で1年3ヶ月です'], ['今日で2周年です']])
const end = { id: 'start', name: '', day: '2026-01-31' }
assert.deepEqual([on('2026-02-28', end), on('2026-03-28', end), on('2026-03-31', end), on('2026-04-30', end)], [['今日で1ヶ月です'], [], ['今日で2ヶ月です'], ['今日で3ヶ月です']])
const birthday = { id: 'x', name: '誕生日', day: '2000-02-29', yearly: 1 }
assert.deepEqual([on('2027-02-28', birthday).length, on('2028-02-28', birthday).length, on('2028-02-29', birthday).length], [1, 0, 1])
assert.deepEqual([on('2027-03-03', { id: 'y', name: '旅行', day: '2027-03-03', yearly: 0 }), on('2028-03-03', { id: 'y', name: '旅行', day: '2027-03-03', yearly: 0 })], [['今日は「旅行」です'], []])
assert.equal(new Date(nextMorning(Date.parse('2027-01-01T08:59:00+09:00'))).toISOString(), '2027-01-01T00:00:00.000Z')
assert.equal(new Date(nextMorning(Date.parse('2027-01-01T09:00:00+09:00'))).toISOString(), '2027-01-02T00:00:00.000Z')
assert.deepEqual(notices.call({ rows: () => [{ id: 'z', name: '旅行', icon: 'plane', tint: 'sky', day: '2027-03-03' }] }, '2027-03-03'), [{ title: '今日は「旅行」です', icon: 'plane', tint: 'sky' }])
// おやすみ時間。日をまたいでもよく、終わりの時刻は含まない
const quiet = (from, to, at) => isQuiet({ quiet: { from, to } }, Date.parse(`2027-01-01T${at}:00+09:00`))
assert.deepEqual([quiet(1380, 420, '22:59'), quiet(1380, 420, '23:00'), quiet(1380, 420, '06:59'), quiet(1380, 420, '07:00')], [false, true, true, false])
assert.deepEqual([quiet(780, 840, '12:59'), quiet(780, 840, '13:30'), quiet(780, 840, '14:00'), isQuiet({ quiet: null })], [false, true, false, false])
console.log('OK')
