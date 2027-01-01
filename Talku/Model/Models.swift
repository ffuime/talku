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
    /// まだ送れていないものの番号。いちばん下に並ぶ
    static let waiting = Int.max

    @Attribute(.unique) var id: String
    var roomID: String
    var authorID: String
    var text: String
    var sentAt: Date
    var seq: Int

    var isWaiting: Bool { seq == Self.waiting }

    init(id: String = UUID().uuidString, roomID: String, authorID: String, text: String, sentAt: Date = Date(), seq: Int = Message.waiting) {
        self.id = id
        self.roomID = roomID
        self.authorID = authorID
        self.text = text
        self.sentAt = sentAt
        self.seq = seq
    }
}

extension Date {
    init(milliseconds: Double) { self.init(timeIntervalSince1970: milliseconds / 1000) }
    var milliseconds: Double { (timeIntervalSince1970 * 1000).rounded() }
}
