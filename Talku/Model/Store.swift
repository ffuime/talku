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

    private struct Saved: Codable {
        /// どの組の、どの席のデータか。違っていたら使わない
        var owner = ""
        var rev = 0
        var people: [String: Person] = [:]
        var invite: String?
        var reads: [String: Int] = [:]
        var outbox: [Op] = []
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
        account = nil
        if file != nil { Account.save(nil) }
        wipe()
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

    func send(_ text: String, to room: Room) {
        let message = Message(roomID: room.id, authorID: myID, text: text)
        context.insert(message)
        room.lastText = text
        room.updatedAt = message.sentAt
        enqueue(Op(t: "send", id: message.id, room: room.id, text: text))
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
        struct MessageRow: Decodable { let id: String, room: String, author: String, seq: Int, sent: Double, text: String }

        let rev: Int, more: Bool, invite: String?
        let members: [Person], rooms: [RoomRow], prefs: [Pref], reads: [Read], messages: [MessageRow]
    }

    /// 1回分のやり取り。まだ続きがあれば true
    private func exchange() async throws -> Bool {
        struct Body: Encodable { let since: Int, ops: [Op] }
        let now = account, ops = Array(state.outbox.prefix(50))
        let reply: Reply = try await call("POST", "sync", body: Body(since: state.rev, ops: ops))
        guard now == account else { return false }
        state.outbox.removeFirst(ops.count)
        // 返事を待つあいだに手元で変えたものは、次のやり取りの返事で反映する
        if state.outbox.isEmpty || reply.more { try apply(reply) }
        store()
        return reply.more || !state.outbox.isEmpty
    }

    private func apply(_ reply: Reply) throws {
        try withAnimation {
            for person in reply.members { state.people[person.id] = person }
            for read in reply.reads { state.reads[read.room] = read.read }
            state.invite = reply.invite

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
                    let sent = Date(milliseconds: row.sent)
                    if let message = known[row.id] {
                        message.seq = row.seq
                        message.sentAt = sent
                    } else {
                        context.insert(Message(id: row.id, roomID: row.room, authorID: row.author, text: row.text, sentAt: sent, seq: row.seq))
                    }
                    touched.insert(row.room)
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
        let id = room.id, mine = myID, read = room.readSeq
        var last = FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id }, sortBy: [SortDescriptor(\.seq, order: .reverse), SortDescriptor(\.sentAt, order: .reverse)])
        last.fetchLimit = 1
        let message = try context.fetch(last).first
        room.lastText = message?.text
        room.updatedAt = message?.sentAt ?? room.createdAt
        room.unread = try context.fetchCount(FetchDescriptor<Message>(predicate: #Predicate { $0.roomID == id && $0.authorID != mine && $0.seq > read }))
    }

    // MARK: つなぎっぱなしの通信

    /// 開いているルーム。開いているあいだは、そのルームの通知が来ない
    func view(_ room: String?) {
        viewing = room
        tellViewing()
    }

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
                    if case .string(let text) = message, let rev = Int(text), rev > state.rev { Task { await sync() } }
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
        case notMember, other(String)

        var errorDescription: String? {
            switch self {
            case .notMember: "紐付けが切れています。"
            case .other(let text): text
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
        case (429, _): throw Problem.other("少し待ってから、もう一度試してください。")
        default: throw Problem.other("うまくいきませんでした(\(status))。")
        }
    }

    #if DEBUG
    /// 見本データを入れる。通信はしない
    func demo(_ people: [Person], reads: [String: Int], invite: String? = nil) {
        account = Account(token: "DEMO22.0", me: "1")
        isOffline = true
        state = Saved(people: Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) }), invite: invite, reads: reads)
        publish()
        isOn = true
    }
    #endif
}
