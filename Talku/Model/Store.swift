import SwiftData
import SwiftUI

/// 2人のデータ。手元の操作をすぐ画面に出し、あとからサーバーとそろえる。
///
/// サーバーからはWebSocketで「変わった」ことだけが届き、中身は sync で取りに行く。
@MainActor @Observable
final class Store {
    static let shared = Store()
    nonisolated static let server = URL(string: "https://talku.ffui.me")!

    private(set) var isOn = false
    private(set) var people: [String: Person] = [:]
    private(set) var invite: String?
    /// 相手が、それぞれのルームをどこまで読んだか
    private(set) var partnerReads: [String: Int] = [:]
    private(set) var stickers: [StickerItem] = []
    private(set) var dates: [Anniversary] = []
    private(set) var problem: String?
    /// 画面で一度だけ知らせること
    var notice: String?

    var myID: String { account?.me ?? "1" }
    var me: Person? { people[myID] }
    var partner: Person? { people.values.first { $0.id != myID } }

    @ObservationIgnored private var account: Account?
    @ObservationIgnored private var state = Saved()
    @ObservationIgnored private var context: ModelContext!
    /// なければ、状態を保存しない(見本データとテスト)
    @ObservationIgnored private var file: URL?
    @ObservationIgnored private var base = Store.server
    @ObservationIgnored private var isOffline = false
    @ObservationIgnored private var running: Task<Void, Never>?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var link: Task<Void, Never>?
    @ObservationIgnored private var socket: URLSessionWebSocketTask?
    @ObservationIgnored private var viewing: String?
    @ObservationIgnored private var uploading: Task<Void, Never>?
    @ObservationIgnored private var shrinking: Task<Void, Never>?
    @ObservationIgnored private var lastShrink = Date.distantPast
    /// いま送っている途中の操作
    @ObservationIgnored private var inFlight: Set<String> = []

    private struct Saved: Codable {
        /// どの組の、どの席のデータか。違っていたら使わない
        var owner = ""
        var rev = 0
        var people: [String: Person] = [:]
        var invite: String?
        var reads: [String: Int] = [:]
        var outbox: [Op] = []
        var stickers: [String: StickerItem] = [:]
        var dates: [String: Anniversary] = [:]
    }

    static var defaultFile: URL { URL.applicationSupportDirectory.appending(path: "state.json") }

    // MARK: 始める

    func start(_ context: ModelContext, file: URL?, server: URL = Store.server) {
        self.context = context
        self.file = file
        base = server
        StatusEnd.run = { id in await Store.shared.endStatus(id) }
        guard file != nil else { return }
        account = Account.load()
        if let data = try? Data(contentsOf: Store.defaultFile), let saved = try? JSONDecoder().decode(Saved.self, from: data) { state = saved }
        if state.owner != owner { wipe() }
        publish()
        // 数え方が変わった版に上げたときのために、始めに数え直す
        for room in (try? context.fetch(FetchDescriptor<Room>())) ?? [] { try? refresh(room) }
        isOn = account != nil
    }

    private var owner: String { account.map { "\($0.couple).\($0.me)" } ?? "" }

    /// 手元のデータを消す。サーバーに残っているものは、次の sync で全部戻る
    private func wipe() {
        state = Saved(owner: owner)
        try? context.delete(model: Message.self)
        try? context.delete(model: Room.self)
        try? context.save()
        store()
    }

    private func publish() {
        if people != state.people { people = state.people }
        if invite != state.invite { invite = state.invite }
        if partnerReads != state.reads { partnerReads = state.reads }
        let stickers = state.stickers.values.sorted { $0.at > $1.at }, dates = state.dates.values.sorted { ($0.day, $0.id) < ($1.day, $1.id) }
        if self.stickers != stickers { self.stickers = stickers }
        if self.dates != dates { self.dates = dates }
    }

    private func store() {
        guard file != nil, let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        // ロック中に終了ボタンが押されても書けるようにする
        try? data.write(to: Store.defaultFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: 紐付け

    struct Profile: Encodable { var name: String, icon: String, tint: String, photo: String? }
    private struct Entry: Decodable { let token: String, me: String }

    var inviteURL: URL? { invite.map { base.appending(path: "i/\($0)") } }

    func photoURL(_ hash: String) -> URL? { account.map { base.appending(path: "a/\($0.couple)/\(hash)") } }

    /// 招待のリンクでもコードでも、12文字のコードを取り出す
    nonisolated static func inviteCode(from text: String) -> String? {
        let code = (text.split(separator: "/").last.map(String.init) ?? "").uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return code.count == 12 ? code : nil
    }

    func create(_ me: Profile) async throws {
        try await enter(call("POST", "couples", body: ["me": me]))
    }

    func join(_ invite: String, _ me: Profile) async throws {
        struct Body: Encodable { let invite: String, me: Profile }
        try await enter(call("POST", "join", body: Body(invite: invite, me: me)))
    }

    private func enter(_ entry: Entry) async throws {
        account = Account(token: entry.token, me: entry.me)
        if file != nil { Account.save(account) }
        wipe()
        publish()
        isOn = true
        await sync()
        connect()
    }

    /// 相手が来る前だけ、やめられる
    func cancelInvite() async throws {
        let _: Empty = try await call("DELETE", "couple")
        close()
    }

    /// 自分だけが抜ける。このiPhoneからは消え、相手には残る
    func leave() async throws {
        // 送りかけのものは、先に届けておく
        await sync()
        // 抜けたことでサーバーが通信を切っても、「切れました」と出さない
        disconnect()
        do {
            let _: Empty = try await call("POST", "leave")
        } catch {
            connect()
            throw error
        }
        close()
    }

    /// 相手の席への招待を作り直す
    func renewInvite() async throws {
        struct Reply: Decodable { let invite: String }
        let reply: Reply = try await call("POST", "invite")
        state.invite = reply.invite
        publish()
        store()
    }

    private func close() {
        disconnect()
        shrinking?.cancel()
        uploading?.cancel()
        lastShrink = .distantPast
        account = nil
        if file != nil { Account.save(nil) }
        wipe()
        Files.wipe()
        Faces.wipe()
        publish()
        isOn = false
        Task { await Live.end(except: nil) }
    }

    /// Barkのキーを登録する。サーバーがその場で試しに1通送り、届けられたら登録される。nil なら外す
    func setBark(_ key: String?) async throws {
        struct Body: Encodable {
            let key: String?
            private enum Key: CodingKey { case key }
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: Key.self)
                try container.encode(key, forKey: .key)
            }
        }
        let _: Empty = try await call("POST", "bark", body: Body(key: key))
        await sync()
    }

    // MARK: 操作

    func room(_ id: String) -> Room? {
        try? context.fetch(FetchDescriptor<Room>(predicate: #Predicate { $0.id == id })).first
    }

    func message(_ id: String) -> Message? {
        try? context.fetch(FetchDescriptor<Message>(predicate: #Predicate { $0.id == id })).first
    }

    /// 送り方。送信ボタンの長押しで選ぶ
    struct Way {
        var reply: String?
        var isSilent = false
        var isHidden = false
        var due: Date?
    }

    /// file を渡すと、先にファイルを送ってからメッセージを送る
    @discardableResult
    func send(_ kind: MessageKind = .text, text: String = "", data: MessageData? = nil, file: Data? = nil, to room: Room, way: Way = Way()) -> String {
        if let file, let key = data?.key { Files.keep(file, key) }
        let message = Message(roomID: room.id, authorID: myID, kind: kind, text: text, data: data, sentAt: way.due ?? Date(),
                              seq: way.due == nil ? Message.waiting : Message.scheduled, replyID: way.reply)
        message.isSealed = way.isHidden && kind == .text && !room.isLocked
        context.insert(message)
        if way.due == nil {
            room.lastText = message.summary
            room.updatedAt = message.sentAt
        }
        if let reply = way.reply, let target = self.message(reply), target.laterBy == myID {
            target.laterBy = nil
            room.laters = max(0, room.laters - 1)
        }
        enqueue(Op(t: "send", id: message.id, room: room.id, text: text, kind: kind.rawValue, hidden: way.isHidden, data: data, reply: way.reply,
                   silent: way.isSilent, due: way.due.map { Int($0.milliseconds) }, upload: file == nil ? nil : data?.key))
        return message.id
    }

    func edit(_ message: Message, text: String) {
        guard message.text != text else { return }
        message.text = text
        if !message.isScheduled { message.isEdited = true }
        enqueue(Op(t: "edit", id: message.id, text: text))
        touch(message.roomID)
    }

    /// 文を送る。「@ルーム名」があれば、そのルームにも同じものを送る
    @discardableResult
    func say(_ text: String, in room: Room, way: Way = Way()) -> String {
        let others = rooms.filter { $0.id != room.id }
        let known = others.map { Mention(room: $0.id, name: $0.name) }
        var mentions: [Mention] = []
        for hit in Mention.find(in: text, known) where mentions.count < 10 && !mentions.contains(hit.mention) { mentions.append(hit.mention) }
        let id = send(text: text, data: mentions.isEmpty ? nil : MessageData(mentions: mentions), to: room, way: way)
        for target in others where mentions.contains(where: { $0.room == target.id }) {
            let copy = Mention.copy(text, for: target.id, mentions), left = mentions.filter { !Mention.find(in: copy, [$0]).isEmpty }
            // 知らせは、元のルームの1通だけにする
            let way = Way(isSilent: true, isHidden: way.isHidden, due: way.due)
            send(text: copy, data: MessageData(mentions: left.isEmpty ? nil : left, from: room.id), to: target, way: way)
        }
        return id
    }

    /// 送信予約の時刻を変える。nil なら今すぐ送る
    func reschedule(_ message: Message, to due: Date?) {
        if let due { message.sentAt = due }
        enqueue(Op(t: "due", id: message.id, due: Int((due ?? Date().addingTimeInterval(-1)).milliseconds)))
    }

    /// 同じ絵文字をもう一度選ぶと外れる
    func react(_ message: Message, _ emoji: String) {
        let new = message.reactions[myID] == emoji ? nil : emoji
        message.reactions[myID] = new
        enqueue(Op(t: "react", id: message.id, emoji: new))
    }

    func setPinned(_ message: Message, _ value: Bool) {
        message.isPinned = value
        enqueue(Op(t: "pin", id: message.id, value: value))
    }

    func unseal(_ message: Message) {
        message.isSealed = false
        touch(message.roomID)
    }

    func setLater(_ message: Message, _ value: Bool) {
        message.laterBy = value ? myID : nil
        enqueue(Op(t: "later", id: message.id, value: value))
        touch(message.roomID)
    }

    /// 自分の画面からだけ消す
    func hide(_ messages: [Message]) { drop(messages, "hide") }

    func unsend(_ message: Message) { drop([message], "unsend") }

    private func drop(_ messages: [Message], _ type: String) {
        let rooms = Set(messages.map(\.roomID))
        for message in messages {
            let id = message.id, isWaiting = message.isWaiting
            context.delete(message)
            // まだ送っていないものは、送るのをやめるだけでよい
            if let index = state.outbox.firstIndex(where: { $0.id == id && $0.t == "send" }), !inFlight.contains(state.outbox[index].op) {
                state.outbox.remove(at: index)
            } else {
                enqueue(Op(t: isWaiting ? "unsend" : type, id: id))
            }
        }
        try? context.save()
        store()
        rooms.forEach(touch)
    }

    private func touch(_ id: String) {
        try? context.save()
        if let room = room(id) { try? refresh(room) }
    }

    /// 下から数えて何番目か。離れたメッセージへ飛ぶときに、そこまで読み込む
    func depth(of message: Message) -> Int {
        let room = message.roomID, seq = message.seq
        return (try? context.fetchCount(FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == room && $0.seq >= seq }))) ?? 0
    }

    /// ルームの中から、当てはまるものを新しい順に
    func lines(in room: Room, _ matches: (Message) -> Bool) -> [Line] {
        let id = room.id
        let all = (try? context.fetch(FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id },
                                                               sortBy: [SortDescriptor(\.seq, order: .reverse), SortDescriptor(\.sentAt, order: .reverse)]))) ?? []
        return all.filter(matches).map(Line.init)
    }

    var rooms: [Room] { (try? context.fetch(FetchDescriptor<Room>())) ?? [] }

    /// 開けているルーム全部から、新しい順に。ロックしたルームは、認証するまで入れない。予約は除く。
    /// 多くても画面が止まらないように、ルームごとに区切る
    func lines(kind: MessageKind? = nil) async -> [Line] {
        var found: [Line] = []
        let raw = kind?.rawValue ?? "", isAny = kind == nil, scheduled = Message.scheduled
        for id in rooms.filter(Guard.shared.isOpen).map(\.id) {
            let fetch = FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id && $0.seq < scheduled && (isAny || $0.kindRaw == raw) })
            found += ((try? context.fetch(fetch)) ?? []).map(Line.init)
            await Task.yield()
            if Task.isCancelled { return [] }
        }
        return found.sorted { ($0.sentAt, $0.seq) > ($1.sentAt, $1.seq) }
    }

    /// いちばん新しいものから limit 件。古い順に並べて返す
    func recent(in room: Room, limit: Int) -> [Line] {
        let id = room.id, scheduled = Message.scheduled
        var fetch = FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id && $0.seq < scheduled },
                                             sortBy: [SortDescriptor(\.seq, order: .reverse), SortDescriptor(\.sentAt, order: .reverse)])
        fetch.fetchLimit = limit
        return ((try? context.fetch(fetch)) ?? []).reversed().map(Line.init)
    }

    // MARK: スタンプと記念日

    func addSticker(_ png: Data) {
        let key = UUID().uuidString, id = UUID().uuidString
        Files.keep(png, key)
        state.stickers[id] = StickerItem(id: id, key: key, at: Date().milliseconds)
        withAnimation { publish() }
        enqueue(Op(t: "sticker", id: id, key: key, upload: key))
    }

    func deleteSticker(_ sticker: StickerItem) {
        state.stickers[sticker.id] = nil
        withAnimation { publish() }
        enqueue(Op(t: "sticker.delete", id: sticker.id))
    }

    func save(_ date: Anniversary) {
        state.dates[date.id] = date
        withAnimation { publish() }
        enqueue(Op(t: "date", id: date.id, name: date.name, icon: date.icon, tint: date.tint, day: date.day, yearly: date.yearly))
    }

    func delete(_ date: Anniversary) {
        state.dates[date.id] = nil
        withAnimation { publish() }
        enqueue(Op(t: "date.delete", id: date.id))
    }

    /// 届いているところまでを既読にする
    func read(_ room: Room) {
        let id = room.id, mine = myID, waiting = Message.waiting
        var latest = FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id && $0.authorID != mine && $0.seq < waiting },
                                              sortBy: [SortDescriptor(\.seq, order: .reverse)])
        latest.fetchLimit = 1
        if room.unread != 0 { room.unread = 0 }
        guard let seq = try? context.fetch(latest).first?.seq, seq > room.readSeq else { return }
        room.readSeq = seq
        enqueue(Op(t: "read", room: id, seq: seq))
    }

    func setPinned(_ rooms: [Room], _ value: Bool) {
        for room in rooms where room.isPinned != value {
            room.isPinned = value
            enqueue(Op(t: "pref", room: room.id, pinned: value))
        }
    }

    func setHidden(_ rooms: [Room], _ value: Bool) {
        for room in rooms where room.isHidden != value {
            room.isHidden = value
            enqueue(Op(t: "pref", room: room.id, hidden: value))
        }
    }

    func setMuted(_ room: Room, _ value: Bool) {
        room.isMuted = value
        enqueue(Op(t: "pref", room: room.id, muted: value))
    }

    func save(_ room: Room?, name: String, icon: String, tint: Tint, isLocked: Bool) {
        let target = room ?? Room(name: name, icon: icon, tint: tint.rawValue, isLocked: isLocked)
        if room == nil { context.insert(target) }
        target.name = name
        target.icon = icon
        target.tint = tint
        target.isLocked = isLocked
        enqueue(Op(t: "room", id: target.id, name: name, icon: icon, tint: tint.rawValue, locked: isLocked))
    }

    func setLocked(_ room: Room, _ value: Bool) {
        save(room, name: room.name, icon: room.icon, tint: room.tint, isLocked: value)
    }

    func delete(_ rooms: [Room]) {
        for room in rooms {
            let id = room.id
            remove(room)
            enqueue(Op(t: "room.delete", room: id))
        }
    }

    private func remove(_ room: Room) {
        let id = room.id
        try? context.delete(model: Message.self, where: #Predicate { $0.roomID == id })
        context.delete(room)
    }

    func setNote(_ text: String, emoji: String?) {
        let isEmpty = text.isEmpty && emoji == nil
        updateMe { $0.note = isEmpty ? nil : Note(text: text, emoji: emoji, at: Date().milliseconds) }
        enqueue(Op(t: "note", text: text, emoji: emoji))
    }

    /// 顔写真は、変えないときは nil、外すときは空文字
    func setProfile(_ profile: Profile) {
        updateMe {
            $0.name = profile.name
            $0.icon = profile.icon
            $0.tint = profile.tint
            if profile.photo == "" { $0.photo = nil }
        }
        enqueue(Op(t: "profile", name: profile.name, icon: profile.icon, tint: profile.tint, photo: profile.photo))
    }

    func setAlerts(_ alerts: Alerts) {
        guard alerts != me?.alerts else { return }
        updateMe { $0.alerts = alerts }
        enqueue(Op(t: "alerts", message: alerts.message, note: alerts.note, status: alerts.status, date: alerts.date, body: alerts.body,
                   quiet: alerts.quiet, sound: alerts.sound))
    }

    struct Usage: Decodable { let files: Int, count: Int, limit: Int, messages: Int }

    /// サーバーで使っている容量
    func usage() async -> Usage? {
        #if DEBUG
        if isOffline { return Usage(files: 48_200_000, count: 96, limit: 800_000_000, messages: 1240) }
        #endif
        return try? await call("GET", "usage")
    }

    func startStatus(_ kind: StatusKind, label: String? = nil) {
        let status = Status(id: UUID().uuidString, kind: kind, label: label, at: Date().milliseconds)
        updateMe { $0.status = status }
        enqueue(Op(t: "status", id: status.id, kind: kind.rawValue, label: label))
        Live.start(status)
    }

    /// ライブアクティビティのボタンからも呼ばれる。送り終わるまで待つ
    func endStatus(_ id: String) async {
        if me?.status?.id == id { updateMe { $0.status = nil } }
        enqueue(Op(t: "status", id: id))
        await Live.end(except: me?.status?.id)
        await sync()
    }

    private func updateMe(_ change: (inout Person) -> Void) {
        guard var me = state.people[myID] else { return }
        change(&me)
        state.people[myID] = me
        withAnimation { publish() }
    }

    private func enqueue(_ op: Op) {
        try? context.save()
        guard !isOffline else { return }
        state.outbox.append(op)
        store()
        Task { await sync() }
    }

    // MARK: そろえる

    func sync() async {
        guard isOn, !isOffline else { return }
        if let running {
            again = true
            return await running.value
        }
        let task = Task {
            repeat {
                again = false
                await run()
            } while again && isOn
            running = nil
        }
        running = task
        await task.value
    }

    private func run() async {
        do {
            while try await exchange() {}
            if problem != nil { problem = nil }
            upload()
            shrinkOld()
        } catch Problem.notMember {
            guard isOn else { return }
            close()
            notice = "紐付けが切れました。相手に招待し直してもらうと、元のトークに戻れます。"
        } catch {
            let text = error.localizedDescription
            if problem != text { problem = text }
        }
    }

    private struct Reply: Decodable {
        struct RoomRow: Decodable { let id: String, name: String, icon: String, tint: String, locked: Bool, created: Double, deleted: Bool }
        struct Pref: Decodable { let room: String, pinned: Bool, hidden: Bool, muted: Bool, read: Int }
        struct Read: Decodable { let room: String, read: Int }
        struct MessageRow: Decodable {
            let id: String, room: String, author: String, seq: Int, sent: Double, text: String, kind: String
            let data: MessageData?, reply: String?, reactions: [String: String], later: String?, due: Double?
            let edited: Bool, pinned: Bool, gone: Bool, hidden: Bool?
        }
        struct StickerRow: Decodable { let id: String, key: String, at: Double, deleted: Bool }
        struct DateRow: Decodable { let id: String, name: String, icon: String, tint: String, day: String, yearly: Bool, deleted: Bool }

        let rev: Int, more: Bool, invite: String?
        let members: [Person], rooms: [RoomRow], prefs: [Pref], reads: [Read], messages: [MessageRow]
        let stickers: [StickerRow], dates: [DateRow]
        /// 受け付けられなかった操作
        let refused: [String]
    }

    /// 1回分のやり取り。まだ続きがあれば true
    private func exchange() async throws -> Bool {
        struct Body: Encodable { let since: Int, ops: [Op] }
        // ファイルを先に送るものは、送り終わるまで待たせる。ほかのものは先に行く
        let now = account, ops = Array(state.outbox.filter { $0.upload == nil }.prefix(50))
        inFlight = Set(ops.map(\.op))
        defer { inFlight = [] }
        let reply: Reply = try await call("POST", "sync", body: Body(since: state.rev, ops: ops))
        guard now == account else { return false }
        let refused = ops.filter { reply.refused.contains($0.op) }
        state.outbox.removeAll { inFlight.contains($0.op) }
        if refused.contains(where: { $0.t == "unsend" }) { notice = "相手が反応したあとなので、取り消せませんでした。" }
        // 手元の見た目だけが先に変わっているので、はじめから取り直してそろえる
        if !refused.isEmpty, state.rev > 0 {
            state.rev = 0
            store()
            return true
        }
        let hasMore = state.outbox.contains { $0.upload == nil }
        // 返事を待つあいだに手元で変えたものは、次のやり取りの返事で反映する
        if !hasMore || reply.more { try apply(reply) }
        store()
        return reply.more || hasMore
    }

    /// ためてあるファイルを1つずつ送る。つながらなければ、次に sync できたときにまた試す
    private func upload() {
        guard uploading == nil, state.outbox.contains(where: { $0.upload != nil }) else { return }
        uploading = Task {
            var isSent = false
            while let op = state.outbox.first(where: { $0.upload != nil }), let key = op.upload {
                do {
                    try await put(key, isPhoto: op.kind == MessageKind.image.rawValue, type: op.t == "sticker" ? "image/png" : "application/octet-stream")
                    if let index = state.outbox.firstIndex(where: { $0.op == op.op }) { state.outbox[index].upload = nil }
                    Files.settle(key)
                    isSent = true
                } catch Problem.refused(let text) {
                    // 大きすぎるなど、やり直しても送れないもの
                    state.outbox.removeAll { $0.op == op.op }
                    if op.t == "sticker", let id = op.id { state.stickers[id] = nil }
                    if op.t == "send", let id = op.id, let message = message(id) {
                        let room = message.roomID
                        withAnimation { context.delete(message) }
                        touch(room)
                    }
                    publish()
                    notice = text
                } catch { break }
                store()
            }
            uploading = nil
            if isSent { await sync() }
        }
    }

    private func put(_ key: String, isPhoto: Bool, type: String) async throws {
        guard let account, let data = Files.pending(key) else { throw Problem.refused("ファイルが見つかりませんでした。") }
        guard data.count <= Files.limit else { throw Problem.refused("30MBより大きいファイルは送れません。") }
        var request = URLRequest(url: base.appending(path: "files/\(key)"), timeoutInterval: 300)
        request.httpMethod = "PUT"
        request.setValue(isPhoto ? Files.photoType(data) : type, forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.upload(for: request, from: data)
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: return
        case 413: throw Problem.refused("30MBより大きいファイルは送れません。")
        case 507: throw Problem.refused("保存場所がいっぱいで、ファイルを送れませんでした。")
        default: throw Problem.other("ファイルを送れませんでした。")
        }
    }

    /// 半年より前の写真を、少しずつ小さくして置き換える。どれを縮めるかはサーバーが決める。
    /// 通信の量が気になるとき(モバイル通信や省データ)は行わない
    private func shrinkOld() {
        guard shrinking == nil, !isOffline, Date().timeIntervalSince(lastShrink) > 3600 else { return }
        lastShrink = Date()
        shrinking = Task(priority: .utility) {
            defer { shrinking = nil }
            struct Old: Decodable { let keys: [String] }
            struct Keep: Encodable { let key: String }
            @MainActor func send(_ method: String, _ path: String, _ body: Data? = nil, type: String = "application/json", isSmall: Bool = false) async -> Data? {
                guard let account, !Task.isCancelled else { return nil }
                var request = URLRequest(url: base.appending(path: path), timeoutInterval: 120)
                request.httpMethod = method
                request.allowsExpensiveNetworkAccess = false
                request.allowsConstrainedNetworkAccess = false
                request.setValue(type, forHTTPHeaderField: "Content-Type")
                request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
                if isSmall { request.setValue("1", forHTTPHeaderField: "X-Small") }
                request.httpBody = body
                guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                return data
            }
            // 一度にたくさんは行わない
            for _ in 0..<5 {
                guard let reply = await send("GET", "old"), let keys = (try? JSONDecoder().decode(Old.self, from: reply))?.keys, !keys.isEmpty else { return }
                for key in keys {
                    var found = Files.kept(key)
                    if found == nil { found = await send("GET", "files/\(key)") }
                    guard let found else { return }
                    if let small = await Files.shrunk(found) {
                        guard await send("PUT", "files/\(key)", small, type: Files.photoType(small), isSmall: true) != nil else { return }
                        Files.replace(key, small)
                    } else {
                        guard await send("POST", "old", try? JSONEncoder().encode(Keep(key: key))) != nil else { return }
                    }
                }
            }
        }
    }

    func download(_ key: String) async -> Data? {
        guard let account, !isOffline else { return nil }
        var request = URLRequest(url: base.appending(path: "files/\(key)"), timeoutInterval: 120)
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    private func apply(_ reply: Reply) throws {
        try withAnimation {
            for person in reply.members { state.people[person.id] = person }
            for read in reply.reads { state.reads[read.room] = read.read }
            state.invite = reply.invite
            for row in reply.stickers { state.stickers[row.id] = row.deleted ? nil : StickerItem(id: row.id, key: row.key, at: row.at) }
            for row in reply.dates {
                state.dates[row.id] = row.deleted ? nil : Anniversary(id: row.id, name: row.name, icon: row.icon, tint: row.tint, day: row.day, yearly: row.yearly)
            }

            var rooms = Dictionary(try context.fetch(FetchDescriptor<Room>()).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var touched: Set<String> = []
            for row in reply.rooms {
                if row.deleted {
                    if let room = rooms.removeValue(forKey: row.id) { remove(room) }
                    state.reads[row.id] = nil
                    continue
                }
                let created = Date(milliseconds: row.created)
                let room = rooms[row.id] ?? Room(id: row.id, name: row.name, icon: row.icon, tint: row.tint, isLocked: row.locked, createdAt: created)
                if rooms[row.id] == nil {
                    context.insert(room)
                    rooms[row.id] = room
                }
                room.name = row.name
                room.icon = row.icon
                room.tintRaw = row.tint
                room.isLocked = row.locked
                room.createdAt = created
                touched.insert(row.id)
            }

            if !reply.messages.isEmpty {
                let ids = reply.messages.map(\.id)
                let known = Dictionary(try context.fetch(FetchDescriptor<Message>(predicate: #Predicate { ids.contains($0.id) })).map { ($0.id, $0) },
                                       uniquingKeysWith: { a, _ in a })
                for row in reply.messages where rooms[row.room] != nil {
                    touched.insert(row.room)
                    if row.gone {
                        if let message = known[row.id] { context.delete(message) }
                        continue
                    }
                    if row.author != myID, row.due == nil, known[row.id] == nil { stopHearing(row.room) }
                    let message = known[row.id] ?? Message(id: row.id, roomID: row.room, authorID: row.author, kind: MessageKind(rawValue: row.kind) ?? .text, data: row.data)
                    message.text = row.text
                    message.seq = row.due == nil ? row.seq : Message.scheduled
                    message.sentAt = Date(milliseconds: row.due ?? row.sent)
                    message.replyID = row.reply
                    message.isEdited = row.edited
                    message.isPinned = row.pinned
                    message.laterBy = row.later
                    message.reactions = row.reactions
                    if known[row.id] == nil {
                        message.isSealed = row.hidden == true && message.kind == .text
                        context.insert(message)
                    }
                }
            }

            for pref in reply.prefs {
                guard let room = rooms[pref.room] else { continue }
                room.isPinned = pref.pinned
                room.isHidden = pref.hidden
                room.isMuted = pref.muted
                room.readSeq = max(room.readSeq, pref.read)
                touched.insert(pref.room)
            }
            for id in touched { if let room = rooms[id] { try refresh(room) } }
            if context.hasChanges { try context.save() }
            state.rev = reply.rev
            publish()
        }
        let status = me?.status
        Task { await Live.end(except: status?.id) }
    }

    /// 一覧に出す、最後のメッセージと未読の数を数え直す
    private func refresh(_ room: Room) throws {
        let id = room.id, mine = myID, read = room.readSeq, scheduled = Message.scheduled, marker: String? = myID
        var last = FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id && $0.seq < scheduled }, sortBy: [SortDescriptor(\.seq, order: .reverse), SortDescriptor(\.sentAt, order: .reverse)])
        last.fetchLimit = 1
        let message = try context.fetch(last).first
        room.lastText = message?.summary
        room.updatedAt = message?.sentAt ?? room.createdAt
        room.unread = try context.fetchCount(FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id && $0.authorID != mine && $0.seq > read }))
        room.laters = try context.fetchCount(FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id && $0.laterBy == marker }))
    }

    // MARK: つなぎっぱなしの通信

    /// 開いているルーム。開いているあいだは、そのルームの通知が来ない
    func view(_ room: String?) {
        viewing = room
        tellViewing()
    }

    /// 閉じたルーム。先に次のルームが開いていれば、そのままにする
    func unview(_ room: String) { if viewing == room { view(nil) } }

    func isViewing(_ room: String) -> Bool { viewing == room }

    private func tellViewing() {
        struct Body: Encodable {
            let room: String?
            private enum Key: CodingKey { case room }
            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: Key.self)
                try container.encode(room, forKey: .room)
            }
        }
        guard let socket, let data = try? JSONEncoder().encode(Body(room: viewing)) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    // MARK: 入力中

    private struct Typing: Codable { let typing: String, isOn: Bool }

    /// 相手が文字を打っているルーム
    private(set) var typingRoom: String?
    @ObservationIgnored private var typingEnd: Task<Void, Never>?
    @ObservationIgnored private var toldTyping: (room: String, at: Date)?

    /// 自分が打っていることを、相手の画面に伝える。続けて打つあいだは、3秒ごとにしか送らない
    func tellTyping(_ room: String, _ isOn: Bool) {
        if isOn, let toldTyping, toldTyping.room == room, Date().timeIntervalSince(toldTyping.at) < 3 { return }
        if !isOn, toldTyping?.room != room { return }
        toldTyping = isOn ? (room, Date()) : nil
        guard let socket, let data = try? JSONEncoder().encode(Typing(typing: room, isOn: isOn)) else { return }
        socket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    /// 合図が6秒来なければ、打つのをやめたものとする
    private func hear(_ signal: Typing) {
        typingEnd?.cancel()
        guard signal.isOn else { return stopHearing(signal.typing) }
        withAnimation(.snappy(duration: 0.3)) { typingRoom = signal.typing }
        typingEnd = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { stopHearing(signal.typing) }
        }
    }

    private func stopHearing(_ room: String) { if typingRoom == room { withAnimation(.snappy(duration: 0.3)) { typingRoom = nil } } }

    func connect() {
        guard isOn, !isOffline, link == nil else { return }
        link = Task { await listen() }
    }

    func disconnect() {
        link?.cancel()
        link = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }

    private func listen() async {
        var delay = 1.0
        while !Task.isCancelled, let account {
            var request = URLRequest(url: base.appending(path: "socket"))
            request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
            let socket = URLSession.shared.webSocketTask(with: request)
            self.socket = socket
            socket.resume()
            tellViewing()
            await sync()
            let ping = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(20))
                    socket.send(.string("ping")) { _ in }
                }
            }
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    delay = 1
                    guard case .string(let text) = message else { continue }
                    if let rev = Int(text) {
                        if rev > state.rev { Task { await sync() } }
                    } else if let signal = try? JSONDecoder().decode(Typing.self, from: Data(text.utf8)) { hear(signal) }
                }
            } catch {}
            ping.cancel()
            socket.cancel()
            try? await Task.sleep(for: .seconds(delay))
            delay = min(delay * 2, 30)
        }
    }

    // MARK: 通信

    enum Problem: LocalizedError {
        case notMember, other(String), refused(String)

        var errorDescription: String? {
            switch self {
            case .notMember: "紐付けが切れています。"
            case .other(let text), .refused(let text): text
            }
        }
    }

    struct Empty: Codable {}
    private struct Failure: Decodable { let error: String }

    private func call<Reply: Decodable>(_ method: String, _ path: String, body: some Encodable = Empty()) async throws -> Reply {
        var request = URLRequest(url: base.appending(path: path), timeoutInterval: 20)
        request.httpMethod = method
        if method != "GET" { request.httpBody = try JSONEncoder().encode(body) }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let account { request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization") }

        let data: Data, response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Problem.other("サーバーにつながりませんでした。")
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 200 { return try JSONDecoder().decode(Reply.self, from: data) }
        switch (status, (try? JSONDecoder().decode(Failure.self, from: data))?.error) {
        case (401, _): throw Problem.notMember
        case (_, "no_invite"): throw Problem.other("この招待は使えません。新しい招待を送ってもらってください。")
        case (_, "bark_failed"): throw Problem.other("Barkに届けられませんでした。キーを確かめてください。")
        case (_, "bark_down"): throw Problem.other("Barkにつながりませんでした。少し待ってから、もう一度試してください。")
        case (429, _): throw Problem.other("少し待ってから、もう一度試してください。")
        default: throw Problem.other("うまくいきませんでした(\(status))。")
        }
    }

    #if DEBUG
    /// 見本データを入れる。通信はしない
    func demo(_ people: [Person], reads: [String: Int], dates: [Anniversary]) {
        account = Account(token: "DEMO22.0", me: "1")
        isOffline = true
        state = Saved(people: Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) }), reads: reads,
                      dates: Dictionary(uniqueKeysWithValues: dates.map { ($0.id, $0) }))
        publish()
        isOn = true
    }
    #endif
}
