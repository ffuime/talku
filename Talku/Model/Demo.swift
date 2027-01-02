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

        for text in ["abcDEF123456", "abcDEF\n123456", "https://api.day.app abcDEF123456", "https://api.day.app/abcDEF123456/https://api.day.app/abcDEF123456/", " https://api.day.app/abcDEF123456/ ", "curl -X GET 'https://api.day.app/abcDEF123456/title/body?group=example&ttl=600'",
                     #"curl -X "POST" "https://api.day.app/push" -d $'{"body": "a", "device_key": "abcDEF123456"}'"#] {
            precondition(BarkScreen.key(from: text) == "abcDEF123456")
        }
        precondition(BarkScreen.key(from: "https://example.com/") == nil)
        let noon = Days.date("2027-01-01")!
        precondition(Days.coming(from: Days.date("2026-02-14")!, after: noon).map(\.title) == ["11ヶ月", "1周年", "1年1ヶ月", "400日目"])
        precondition(Days.coming(from: Days.date("2026-12-31")!, after: noon).last?.title == "1周年")
        precondition(Days.passed(from: Days.date("2026-02-14")!, to: noon) == "10ヶ月と18日")

        let container = try! ModelContainer(for: Room.self, Message.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let context = container.mainContext
        // -asks YES を渡すと、ロックの画面も本物と同じに出す
        Guard.shared.alwaysPasses = !UserDefaults.standard.bool(forKey: "asks")
        Passcode.shared.reset()
        // 見た目の設定が、前の回から残らないようにする
        for key in ["look.theme", "look.mode", "look.light", "look.dark", "look.font", Prefs.key] { UserDefaults.standard.removeObject(forKey: key) }
        // -photo YES を渡すと、写真の背景にする
        if UserDefaults.standard.bool(forKey: "photo") {
            let url = Backdrop.url("photo-demo")
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? face("fox", UIColor(hex: 0x3A6EA5), UIColor(hex: 0xF4B860)).jpegData(compressionQuality: 0.9)?.write(to: url)
            Prefs.shared.values.backdrops[""] = "photo-demo"
            Prefs.shared.values.blurs["photo-demo"] = 0.5
        } else {
            Prefs.shared.values = Prefs.Values()
        }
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
        ], reads: ["main": 18, "trip": 40], dates: [
            Anniversary(id: Anniversary.startID, name: "付き合った日", icon: "heart", tint: "rose", day: Days.text(now.addingTimeInterval(-321 * 24 * hour)), yearly: true),
            Anniversary(id: "birthday", name: "心の誕生日", icon: "cake", tint: "pink", day: "2003-05-12", yearly: true),
            Anniversary(id: "travel", name: "旅行", icon: "plane", tint: "sky", day: Days.text(now.addingTimeInterval(20 * 24 * hour)), yearly: false),
        ])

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
        // -fog YES を渡すと、まだ開いていない隠されたメッセージを足す
        if UserDefaults.standard.bool(forKey: "fog") {
            let message = Message(roomID: "main", authorID: "2", text: "今夜は、君の好きなハンバーグにしたよ", sentAt: now.addingTimeInterval(-minute), seq: seq)
            message.isSealed = true
            context.insert(message)
            seq += 1
            made["main"]?.lastText = message.summary
            made["main"]?.updatedAt = message.sentAt
        }
        Files.demo(face("cat", .clear, UIColor(hex: 0x5A9F84)), "demo-icon")
        Links.shared.demo("https://ffui.me/qicons/", Links.Card(title: "Qicons", picture: "demo-icon", isIcon: true))
        add("memo", "1", 4 * hour, "アイコンはffui.me/qicons/で見られるよ")
        add("memo", "2", 3 * hour, "牛乳と卵、あと電池")
        add("secret", "2", 5 * hour, "誰にも言わないでね")
        add("trip", "1", 80 * hour, "新幹線は10時の便をとったよ")
        fillTrip(context, seq: &seq, now: now)
        made["trip"]?.lastText = "スタンプ"
        made["trip"]?.updatedAt = now.addingTimeInterval(-60 * minute)
        made["memo"]?.unread = 1
        made["secret"]?.unread = 1
        made["trip"]?.isPinned = true
        made["trip"]?.laters = 1
        made["trip"]?.isMuted = true
        try? context.save()
    }

    /// いろいろな種類のメッセージを入れたルーム
    private static func fillTrip(_ context: ModelContext, seq: inout Int, now: Date) {
        Files.demo(face("whale", UIColor(hex: 0x8CC4E8), UIColor(hex: 0x36577C)), "demo-photo")
        @discardableResult func add(_ author: String, _ minutes: Double, _ kind: MessageKind = .text, _ text: String = "", _ data: MessageData? = nil, reply: String? = nil) -> Message {
            let message = Message(roomID: "trip", authorID: author, kind: kind, text: text, data: data, sentAt: now.addingTimeInterval(-minutes * 60), seq: seq, replyID: reply)
            context.insert(message)
            seq += 1
            return message
        }
        let album = [("onigiri", 0xF3C9B8, 0xC2452D, 360.0, 480.0), ("cherry-blossom", 0xF9DCE6, 0xD86C93, 480, 360), ("sunflower", 0xD9E4EE, 0x4A6079, 480, 480), ("strawberry", 0xE6DDF2, 0x7A5EA8, 400, 480)]
        for (index, (icon, back, front, width, height)) in album.enumerated() {
            Files.demo(face(icon, UIColor(hex: UInt32(back)), UIColor(hex: UInt32(front)), CGSize(width: width, height: height)), "demo-album-\(index)")
            add("1", 100, .image, "", MessageData(key: "demo-album-\(index)", width: width, height: height, group: "demo-album"))
        }
        add("2", 90, .image, "", MessageData(key: "demo-photo", width: 480, height: 480))
        Files.demo(face("turtle", UIColor(hex: 0xCFE3F1), UIColor(hex: 0x2E5A7E)), "demo-link")
        Links.shared.demo("https://ffui.me/", Links.Card(title: "富士山のふもとを歩く、1泊2日の旅", picture: "demo-link", isIcon: false))
        let question = add("2", 89, .text, "ここ行きたい！ https://ffui.me/")
        question.isPinned = true
        question.reactions = ["1": "❤️"]
        add("1", 80, .text, "いいね、2日目に行こう", reply: question.id).isEdited = true
        add("1", 78, .file, "", MessageData(key: "demo-file", name: "旅のしおり.pdf", size: 1_240_000))
        add("2", 70, .voice, "", MessageData(key: "demo-voice", seconds: 14))
        add("2", 69, .location, "", MessageData(name: "富士急ハイランド", lat: 35.4869, lng: 138.7806)).laterBy = "1"
        add("2", 62, .sticker, "", MessageData(icon: "star-eyes", tint: "amber"))
        add("1", 60, .sticker, "", MessageData(icon: "thumbs-up", tint: "brand"))
        context.insert(Message(roomID: "trip", authorID: "1", text: "いよいよ明日だね！", sentAt: now.addingTimeInterval(24 * 3600), seq: Message.scheduled))
    }

    private static func face(_ icon: String, _ back: UIColor, _ front: UIColor, _ size: CGSize = CGSize(width: 480, height: 480)) -> UIImage {
        return UIGraphicsImageRenderer(size: size).image { renderer in
            back.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            UIImage(named: "q-\(icon)-fill")?.withTintColor(front).draw(in: CGRect(x: size.width / 2 - 170, y: size.height / 2 - 150, width: 340, height: 340))
        }
    }
}
#endif
