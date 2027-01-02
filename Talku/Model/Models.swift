import Foundation
import SwiftData

/// 2人のうちの1人。席の番号("1" か "2")で区別する
struct Person: Codable, Identifiable, Equatable {
    let id: String
    var name: String, icon: String, tint: String
    /// 顔写真の名前。中身は Faces が取ってくる
    var photo: String?
    var note: Note?
    var status: Status?
    var notifies = false
    /// 紐付けを解除して抜けた。招待し直せば戻れる
    var gone: Bool?
    /// 知らせの受け取り方。自分の分だけ届く
    var alerts: Alerts?

    var color: Tint { Tint(rawValue: tint) ?? .brand }
}

/// 知らせの受け取り方
struct Alerts: Codable, Equatable {
    /// 音を鳴らさない時間。0時からの分で表す
    struct Quiet: Codable, Equatable {
        var from = 23 * 60
        var to = 7 * 60
    }

    var message = true, note = true, status = true, date = true
    /// 通知に中身を出す
    var body = true
    var quiet: Quiet?
    /// Barkの音の名前。nil ならいつもの音
    var sound: String?
}

/// つぶやき。24時間で消える
struct Note: Codable, Equatable {
    static let limit = 30
    static let life: TimeInterval = 24 * 60 * 60

    var text: String
    var emoji: String?
    /// 1970年からのミリ秒
    var at: Double

    var end: Date { Date(milliseconds: at).addingTimeInterval(Self.life) }
}

struct Status: Codable, Equatable {
    var id: String
    var kind: StatusKind
    var label: String?
    var at: Double

    var title: String { label ?? kind.title }
}

/// 手元で行った操作。つながらないあいだもためておき、あとで送る
struct Op: Codable {
    var op = UUID().uuidString
    var t: String
    var id: String?, room: String?, text: String?, name: String?, icon: String?, tint: String?, photo: String?
    var emoji: String?, kind: String?, label: String?
    var seq: Int?
    var locked: Bool?, pinned: Bool?, hidden: Bool?, muted: Bool?
    var data: MessageData?, reply: String?, key: String?, day: String?
    var silent: Bool?, value: Bool?, yearly: Bool?
    /// 1970年からのミリ秒
    var due: Int?
    var message: Bool?, note: Bool?, status: Bool?, date: Bool?, body: Bool?, quiet: Alerts.Quiet?, sound: String?
    /// 先に送るファイルの名前。送り終わったら消す
    var upload: String?
}

enum MessageKind: String, Codable {
    case text, image, file, voice, location, sticker

    /// 一覧や返信の見出しに出す言葉
    var title: String {
        switch self {
        case .text: ""
        case .image: "写真"
        case .file: "ファイル"
        case .voice: "ボイスメッセージ"
        case .location: "場所"
        case .sticker: "スタンプ"
        }
    }
}

/// 文字以外のメッセージの中身。種類によって使う欄が違う
struct MessageData: Codable, Equatable {
    /// サーバーに置いたファイルの名前
    var key: String?
    var name: String?
    var width: Double?, height: Double?, seconds: Double?, lat: Double?, lng: Double?
    var size: Int?
    var icon: String?, tint: String?
    /// 一度に選んで送った写真のまとまり
    var group: String?
    /// 文の中の「@ルーム名」
    var mentions: [Mention]?
    /// ほかのルームから「@」で一緒に送られたもの。元のルームの番号
    var from: String?
}

/// 文の中の「@ルーム名」が、どのルームのことか。あとで名前が変わっても、そのルームを指す
struct Mention: Codable, Equatable {
    let room: String
    let name: String

    /// 文の中の「@ルーム名」を探す。長い名前から先に当てる
    static func find(in text: String, _ rooms: [Mention]) -> [(range: Range<String.Index>, mention: Mention)] {
        let rooms = rooms.filter { !$0.name.isEmpty }.sorted { $0.name.count > $1.name.count }
        var found: [(Range<String.Index>, Mention)] = [], start = text.startIndex
        while let at = text[start...].firstIndex(where: { $0 == "@" || $0 == "＠" }) {
            let rest = text[text.index(after: at)...]
            if let hit = rooms.first(where: { rest.hasPrefix($0.name) }) {
                let end = text.index(rest.startIndex, offsetBy: hit.name.count)
                found.append((at..<end, hit))
                start = end
            } else { start = rest.startIndex }
        }
        return found.map { (range: $0.0, mention: $0.1) }
    }

    /// 打ちかけの「@」のあとの文字。メールアドレスのように、英数字に続くものは違う
    static func typing(in text: String) -> (range: Range<String.Index>, query: String)? {
        guard let at = text.lastIndex(where: { $0 == "@" || $0 == "＠" }) else { return nil }
        let rest = text[text.index(after: at)...]
        guard rest.count <= 30, !rest.contains(where: \.isWhitespace) else { return nil }
        if at > text.startIndex, let before = text[text.index(before: at)].unicodeScalars.first, before.isASCII, before.properties.isAlphabetic || before.properties.numericType != nil { return nil }
        return (at..<text.endIndex, String(rest))
    }

    /// そのルームへ送る分の文。頭と終わりにある、そのルームあての「@」は要らないので外す
    static func copy(_ text: String, for room: String, _ mentions: [Mention]) -> String {
        var result = text
        while let hit = find(in: result, mentions).first(where: { $0.mention.room == room && (result[..<$0.range.lowerBound].allSatisfy(\.isWhitespace) || result[$0.range.upperBound...].allSatisfy(\.isWhitespace)) }) {
            result.removeSubrange(hit.range)
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result.isEmpty ? text : result
    }
}

/// 2人で使う、自分たちのスタンプ
struct StickerItem: Codable, Identifiable, Equatable {
    let id: String
    let key: String
    let at: Double
}

struct Anniversary: Codable, Identifiable, Equatable {
    /// 付き合った日。日数と節目の元になる
    static let startID = "start"

    var id: String
    var name: String, icon: String, tint: String
    /// 2027-01-01 の形
    var day: String
    var yearly: Bool

    var color: Tint { Tint(rawValue: tint) ?? .rose }
}

@Model
final class Room {
    @Attribute(.unique) var id: String
    var name: String
    var icon: String
    var tintRaw: String
    var isLocked: Bool
    /// 最後に更新された時刻。メッセージがなければ、作られた時刻
    var updatedAt: Date
    var createdAt: Date
    // ここから下は自分だけの設定
    var isPinned = false
    var isHidden = false
    var isMuted = false
    var readSeq = 0
    var unread = 0
    /// 自分が「あとで返信」を付けたメッセージの数
    var laters = 0
    var lastText: String?

    var tint: Tint {
        get { Tint(rawValue: tintRaw) ?? .brand }
        set { tintRaw = newValue.rawValue }
    }

    init(id: String = UUID().uuidString, name: String, icon: String, tint: String, isLocked: Bool, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.icon = icon
        tintRaw = tint
        self.isLocked = isLocked
        self.createdAt = createdAt
        updatedAt = createdAt
    }

    /// ピン留めが先、そのあとは更新が新しい順
    static func sorted(_ rooms: [Room]) -> [Room] {
        rooms.sorted { $0.isPinned != $1.isPinned ? $0.isPinned : $0.updatedAt > $1.updatedAt }
    }
}

@Model
final class Message {
    /// 送信予約の番号。いつもいちばん下に並ぶ
    static let scheduled = Int.max
    /// まだ送れていないものの番号
    static let waiting = Int.max - 1

    @Attribute(.unique) var id: String
    var roomID: String
    var authorID: String
    var text: String
    /// 送られた時刻。送信予約なら、送る予定の時刻
    var sentAt: Date
    var seq: Int
    var kindRaw = "text"
    var dataJSON: Data?
    var replyID: String?
    var isEdited = false
    var reactionsJSON: Data?
    var isPinned = false
    /// 「あとで返信」を付けた人
    var laterBy: String?
    /// 内容を隠して送られて、このiPhoneではまだ開いていない
    var isSealed = false

    var kind: MessageKind { MessageKind(rawValue: kindRaw) ?? .text }
    var isScheduled: Bool { seq == Self.scheduled }
    var isWaiting: Bool { seq == Self.waiting }
    var isSent: Bool { seq < Self.waiting }

    var data: MessageData { dataJSON.flatMap { try? JSONDecoder().decode(MessageData.self, from: $0) } ?? MessageData() }

    /// 人の番号と、その人の絵文字
    var reactions: [String: String] {
        get { reactionsJSON.flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] }
        set { reactionsJSON = newValue.isEmpty ? nil : try? JSONEncoder().encode(newValue) }
    }

    /// 1行で表したもの
    var summary: String {
        if isSealed { return "1件のメッセージ" }
        return switch kind {
        case .text: text.split(whereSeparator: \.isNewline).joined(separator: " ")
        case .file: data.name ?? kind.title
        case .location: data.name ?? kind.title
        default: kind.title
        }
    }

    init(id: String = UUID().uuidString, roomID: String, authorID: String, kind: MessageKind = .text, text: String = "", data: MessageData? = nil,
         sentAt: Date = Date(), seq: Int = Message.waiting, replyID: String? = nil) {
        self.id = id
        self.roomID = roomID
        self.authorID = authorID
        self.text = text
        self.sentAt = sentAt
        self.seq = seq
        self.replyID = replyID
        kindRaw = kind.rawValue
        dataJSON = data.flatMap { try? JSONEncoder().encode($0) }
    }
}

/// 画面に出すための写し。メッセージが消えたあと、行が動いて消えるあいだも読める
struct Line: Identifiable, Equatable {
    let id: String, roomID: String, authorID: String, text: String
    let sentAt: Date
    let seq: Int
    let kind: MessageKind
    let data: MessageData
    let replyID: String?, laterBy: String?
    let isEdited: Bool, isPinned: Bool, isSealed: Bool
    let reactions: [String: String]
    let summary: String

    var isScheduled: Bool { seq == Message.scheduled }
    var isSent: Bool { seq < Message.waiting }
    /// サーバーに届くのを待っている
    var isWaiting: Bool { !isSent && !isScheduled }
    /// トークの画面での行の番号。まとめて送った写真は、みんな同じ行に入る
    var rowID: String { kind == .image ? data.group ?? id : id }

    init(_ message: Message) {
        id = message.id
        roomID = message.roomID
        authorID = message.authorID
        text = message.text
        sentAt = message.sentAt
        seq = message.seq
        kind = message.kind
        data = message.data
        replyID = message.replyID
        laterBy = message.laterBy
        isEdited = message.isEdited
        isPinned = message.isPinned
        isSealed = message.isSealed
        reactions = message.reactions
        summary = message.summary
    }
}

extension Date {
    init(milliseconds: Double) { self.init(timeIntervalSince1970: milliseconds / 1000) }
    var milliseconds: Double { (timeIntervalSince1970 * 1000).rounded() }
}
