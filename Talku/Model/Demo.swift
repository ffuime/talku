#if DEBUG
import SwiftData
import SwiftUI

/// 操作テストと画面の確認に使う見本データ
@MainActor enum Demo {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }

    static func container() -> ModelContainer {
        precondition("ぷりん ｶﾌｪ Ａbc".searchKey == "プリン カフェ abc")
        precondition(Store.inviteCode(from: "https://talku.ffui.me/i/ABCDEF234567") == "ABCDEF234567")
        precondition(Store.inviteCode(from: "abcdef-234567") == "ABCDEF234567")
        precondition(Store.inviteCode(from: "abc") == nil)

        let container = try! ModelContainer(for: Room.self, Message.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        Guard.shared.alwaysPasses = true
        // -server を渡すと、見本は入れずに手元のサーバーへつなぐ
        if let server = UserDefaults.standard.string(forKey: "server").flatMap({ URL(string: $0) }) {
            Store.shared.start(context, file: nil, server: server)
            return container
        }
        Store.shared.start(context, file: nil)
        fill(context)
        return container
    }

    private static func fill(_ context: ModelContext) {
        let now = Date(), minute = 60.0, hour = 3600.0
        Faces.put(face("fox", UIColor(hex: 0x7B5EA7), UIColor(hex: 0xF0C8A0)), "demo-1")
        Faces.put(face("cat", UIColor(hex: 0xB9A58C), UIColor(hex: 0xFFFFFF)), "demo-2")
        Store.shared.demo([
            Person(id: "1", name: "源", icon: "fox", tint: "purple", photo: "demo-1",
                   note: Note(text: "堺雅人が堺雅人すぎる", emoji: "😂", at: now.milliseconds), status: nil, notifies: true),
            Person(id: "2", name: "心", icon: "cat", tint: "sand", photo: "demo-2",
                   note: Note(text: "紅白どっち勝ったん", emoji: nil, at: now.milliseconds),
                   status: Status(id: "s", kind: .bath, label: nil, at: now.milliseconds), notifies: true),
        ], reads: ["main": 18])

        let rooms = [("main", "メイン", "message-heart", "brand", false), ("memo", "ちょいメモ", "sticky-note", "amber", false),
                     ("secret", "ヒミツのこと", "key", "rose", true), ("trip", "旅行の計画", "plane", "sky", false)]
        var made: [String: Room] = [:]
        for (index, (id, name, icon, tint, isLocked)) in rooms.enumerated() {
            let room = Room(id: id, name: name, icon: icon, tint: tint, isLocked: isLocked, createdAt: now.addingTimeInterval(-Double(index) * hour * 30))
            context.insert(room)
            made[id] = room
        }
        var seq = 1
        func add(_ room: String, _ author: String, _ ago: Double, _ text: String) {
            context.insert(Message(roomID: room, authorID: author, text: text, sentAt: now.addingTimeInterval(-ago), seq: seq))
            seq += 1
            made[room]?.lastText = text
            made[room]?.updatedAt = now.addingTimeInterval(-ago)
        }
        for index in 0..<10 { add("main", index % 3 == 0 ? "1" : "2", 50 * hour - Double(index) * minute, "おとといの話 \(index + 1)") }
        add("main", "2", 26 * hour, "あけましておめでとう！")
        add("main", "1", 26 * hour - minute, "おめでとう🎍 今年もよろしくね")
        add("main", "2", 40 * minute, "今日どこ行く？")
        add("main", "2", 40 * minute, "駅前の喫茶店、新しいパフェが出たらしいよ。いちごがのってて、すごくおいしそうだった")
        add("main", "1", 31 * minute, "行こう！")
        add("main", "1", 31 * minute, "14時に改札でいい？")
        add("main", "2", 12 * minute, "いいよ〜")
        add("main", "1", 10 * minute, "やった")
        add("main", "1", 2 * minute, "先に着いたら\n中で待ってて")
        add("memo", "2", 3 * hour, "牛乳と卵、あと電池")
        add("secret", "2", 5 * hour, "誰にも言わないでね")
        add("trip", "1", 80 * hour, "新幹線は10時の便をとったよ")
        made["memo"]?.unread = 1
        made["secret"]?.unread = 1
        made["trip"]?.isPinned = true
        made["trip"]?.isMuted = true
        try? context.save()
    }

    private static func face(_ icon: String, _ back: UIColor, _ front: UIColor) -> UIImage {
        let size = CGSize(width: 480, height: 480)
        return UIGraphicsImageRenderer(size: size).image { renderer in
            back.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            UIImage(named: "q-\(icon)-fill")?.withTintColor(front).draw(in: CGRect(x: 70, y: 90, width: 340, height: 340))
        }
    }
}
#endif
