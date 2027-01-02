import CoreImage.CIFilterBuiltins
import SwiftUI

/// 使い方の設定。この端末だけのもの
@MainActor @Observable
final class Prefs {
    static let shared = Prefs()
    nonisolated static let key = "prefs"
    static var now: Values { shared.values }

    var values: Values {
        didSet {
            guard values != oldValue, let data = try? JSONEncoder().encode(values) else { return }
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    private init() { values = Values.load() }

    /// メッセージを2回続けて押したときの動き
    enum DoubleTap: String, Codable, CaseIterable, Identifiable {
        case none, react, reply
        var id: String { rawValue }
        var title: String { self == .none ? "なし" : self == .react ? "リアクション" : "返信" }
    }

    /// 送る写真の細かさ
    enum Quality: String, Codable, CaseIterable, Identifiable {
        case light, standard, high
        var id: String { rawValue }
        var title: String { self == .light ? "軽い" : self == .standard ? "標準" : "高画質" }
        /// 長い辺の大きさ
        var pixel: CGFloat { self == .light ? 1280 : self == .standard ? 2048 : 4096 }
        var detail: CGFloat { self == .light ? 0.55 : self == .standard ? 0.68 : 0.82 }
    }

    struct Values: Codable, Equatable {
        var textScale = 1.0
        /// 吹き出しの色。nil ならテーマの色
        var bubble: Tint?
        var partnerBubble: Tint?
        var corner = 19.0
        var showsTime = true
        var showsRead = true
        var showsLinks = true
        /// ルームの番号と、その背景。空の番号は、決めていないルームすべて
        var backdrops: [String: String] = [:]
        /// 背景の写真と、そのぼかし具合(0から1)
        var blurs: [String: Double] = [:]
        /// 長押しのメニューにすぐ出す絵文字
        var quick = ["❤️", "👍", "😂", "🥺", "😮", "🎉"]
        /// スタンプの画面。お気に入りと、自分で作ったカテゴリ
        var stickerTab = "icons"
        var likedStickers: [String] = []
        var boxes: [StickerBox] = []
        var doubleTap = DoubleTap.none
        var vibrates = true
        var returnSends = false
        var quality = Quality.standard
        var locksApp = false
        /// アプリを離れてから、ロックするまでの秒数
        var grace = 0

        /// 項目が増えた版に上げても、前の設定を残す
        static func load() -> Values {
            let plain = Values()
            guard let saved = UserDefaults.standard.data(forKey: Prefs.key), let old = try? JSONSerialization.jsonObject(with: saved) as? [String: Any],
                  let base = try? JSONEncoder().encode(plain), let fresh = try? JSONSerialization.jsonObject(with: base) as? [String: Any],
                  let merged = try? JSONSerialization.data(withJSONObject: fresh.merging(old) { $1 }) else { return plain }
            return (try? JSONDecoder().decode(Values.self, from: merged)) ?? plain
        }
    }
}

/// 手ごたえ。設定で止められる
@MainActor enum Haptic {
    static func tap(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .medium) {
        if Prefs.now.vibrates { UIImpactFeedbackGenerator(style: style).impactOccurred() }
    }

    static func tick() { if Prefs.now.vibrates { UISelectionFeedbackGenerator().selectionChanged() } }
    static func success() { if Prefs.now.vibrates { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
}

// MARK: 吹き出しの色と文字

@MainActor extension Color {
    /// 自分の吹き出し
    static var bubble: Color { Prefs.now.bubble?.color ?? .themeBubble }
    static var bubbleText: Color { Prefs.now.bubble?.textColor ?? Look.shared.color(\.ink) }
    /// 相手の吹き出し。背景が少し透ける
    static var partnerBubble: Color {
        if let tint = Prefs.now.partnerBubble { return tint.color }
        let light = Look.shared.light.page, dark = Look.shared.dark.page
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark).mixed(.white, 0.18).withAlphaComponent(0.7) : UIColor(hex: light).mixed(.black, 0.1).withAlphaComponent(0.7) })
    }
    static var partnerBubbleText: Color { Prefs.now.partnerBubble?.textColor ?? .primary }
    /// リアクションの丸。吹き出しよりも、さらに薄くする
    var faded: Color { mix(with: .page, by: 0.5) }
}

extension Tint {
    /// この色の面に載せる文字の色
    var textColor: Color { Color(uiColor: UIColor { UIColor(onColor($0.userInterfaceStyle == .dark ? .dark : .light)) }) }
}

extension UIColor {
    func mixed(_ other: UIColor, _ amount: CGFloat) -> UIColor {
        var a = (CGFloat.zero, CGFloat.zero, CGFloat.zero, CGFloat.zero), b = a
        getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        other.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        return UIColor(red: a.0 + (b.0 - a.0) * amount, green: a.1 + (b.1 - a.1) * amount, blue: a.2 + (b.2 - a.2) * amount, alpha: 1)
    }
}

@MainActor extension Font {
    /// 吹き出しの文字。設定した大きさにする
    static var message: Font {
        let size = 17 * Prefs.now.textScale
        guard let name = Look.shared.font.name(isBold: false) else { return .system(size: UIFontMetrics(forTextStyle: .body).scaledValue(for: size)) }
        return .custom(name, size: size, relativeTo: .body)
    }
}

// MARK: ルームの背景

struct Backdrop: Identifiable, Equatable {
    let id: String
    let name: String
    /// 上の色と下の色
    let light: [UInt32], dark: [UInt32]

    static let all = [
        Backdrop(id: "asa", name: "アサヤケ", light: [0xFFE9DC, 0xFFF7EF], dark: [0x2B1B1A, 0x15100F]),
        Backdrop(id: "sora", name: "アオゾラ", light: [0xD3E9FB, 0xF3FAFF], dark: [0x10233A, 0x0A131E]),
        Backdrop(id: "wakaba", name: "ワカバ", light: [0xD9EFDF, 0xF5FBF4], dark: [0x13281F, 0x0B1512]),
        Backdrop(id: "fuji", name: "フジイロ", light: [0xE7DEFA, 0xFAF7FF], dark: [0x221A38, 0x110E1B]),
        Backdrop(id: "momo", name: "モモイロ", light: [0xFBDCE7, 0xFFF6F9], dark: [0x331A26, 0x190F14]),
        Backdrop(id: "suna", name: "スナハマ", light: [0xF3E6CC, 0xDCEDF0], dark: [0x2A2416, 0x0F1B20]),
        Backdrop(id: "yoru", name: "ヨゾラ", light: [0x27345C, 0x5A6CA0], dark: [0x0B1026, 0x1F2A52]),
    ]

    static func color(_ light: UInt32, _ dark: UInt32) -> Color { Color(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) }) }
    var top: Color { Self.color(light[0], dark[0]) }
    var bottom: Color { Self.color(light[1], dark[1]) }

    /// そのルームの背景。決めていなければ、すべてのルームのもの
    @MainActor static func chosen(_ room: String) -> String { Prefs.now.backdrops[room] ?? Prefs.now.backdrops[""] ?? "" }

    /// 入力欄の後ろを、だんだん隠す色。写真のときは隠さない
    @MainActor static func fade(_ room: String) -> Color? {
        let chosen = chosen(room)
        return chosen.hasPrefix(photo) ? nil : all.first { $0.id == chosen }?.bottom ?? .page
    }

    // MARK: 写真

    static let photo = "photo-"
    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "backdrops", directoryHint: .isDirectory) }
    static func url(_ id: String) -> URL { folder.appending(path: "\(id).jpg") }

    private static let painter = CIContext()

    /// 写真を、先にぼかした絵にしておく。画面の上でぼかすと、スクロールが重くなる
    nonisolated static func picture(_ url: URL, blur: Double) -> UIImage? {
        guard blur > 0.01 else { return UIImage(contentsOfFile: url.path(percentEncoded: false))?.preparingForDisplay() }
        guard let source = CIImage(contentsOf: url) else { return nil }
        let long = max(source.extent.width, source.extent.height), small = source.transformed(by: CGAffineTransform(scaleX: min(1, 900 / long), y: min(1, 900 / long)))
        let soft = small.clampedToExtent().applyingGaussianBlur(sigma: blur * blur * 34 + 0.5).cropped(to: small.extent)
        return painter.createCGImage(soft, from: small.extent).map { UIImage(cgImage: $0) }
    }

    /// 選んだ写真を置いて、その名前を返す
    static func keep(_ data: Data) async -> String? {
        guard let photo = await Files.photo(data, .standard) else { return nil }
        let id = "\(Self.photo)\(UUID().uuidString)"
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? photo.data.write(to: url(id), options: .atomic)) == nil ? nil : id
    }

    /// 背景を決める。使わなくなった写真は消す。nil なら、すべてのルームのものに合わせる
    @MainActor static func set(_ id: String?, for room: String) {
        withAnimation { Prefs.shared.values.backdrops[room] = id }
        let used = Set(Prefs.now.backdrops.values)
        Prefs.shared.values.blurs = Prefs.now.blurs.filter { used.contains($0.key) }
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        where !used.contains(file.deletingPathExtension().lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }
}

struct BackdropView: View {
    /// 背景の名前。空なら、テーマの色だけ
    let id: String
    @State private var image: UIImage?

    var body: some View {
        if id.hasPrefix(Backdrop.photo) {
            let blur = Prefs.now.blurs[id] ?? 0
            Color.page
                .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
                // ぼかすほど、ライトでは明るく、ダークでは暗くする
                .overlay { Color(.systemBackground).opacity(blur * 0.55) }
                .clipped()
                .task(id: "\(id) \(blur)") {
                    let url = Backdrop.url(id)
                    if let made = await Task.detached(operation: { Backdrop.picture(url, blur: blur) }).value, !Task.isCancelled { image = made }
                }
        } else if let found = Backdrop.all.first(where: { $0.id == id }) {
            LinearGradient(colors: [found.top, found.bottom], startPoint: .top, endPoint: .bottom)
        } else {
            Color.page
        }
    }
}
