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

    var color: Tint { Tint(rawValue: tint) ?? .brand }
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
        switch kind {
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
    let isEdited: Bool, isPinned: Bool
    let reactions: [String: String]
    let summary: String

    var isScheduled: Bool { seq == Message.scheduled }
    var isSent: Bool { seq < Message.waiting }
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
        reactions = message.reactions
        summary = message.summary
    }
}

extension Date {
    init(milliseconds: Double) { self.init(timeIntervalSince1970: milliseconds / 1000) }
    var milliseconds: Double { (timeIntervalSince1970 * 1000).rounded() }
}
