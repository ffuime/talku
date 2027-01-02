import SwiftUI

/// 配色。明るいものと暗いものを6つずつ
struct Theme: Identifiable {
    let id: String
    let name: String
    /// 文字やアイコンに使う色
    let brand: UInt32
    /// 白い文字を載せる面の色
    let fill: UInt32
    let page: UInt32
    /// 設定などで、まとまりの後ろに敷く色
    let group: UInt32

    static let light = [
        Theme(id: "mori", name: "フォレスト", brand: 0x2F7B5F, fill: 0x2F7B5F, page: 0xFFFFFF, group: 0xF1F5F3),
        Theme(id: "sakura", name: "さくら", brand: 0xB84A6E, fill: 0xB84A6E, page: 0xFFF8FA, group: 0xFBEBF0),
        Theme(id: "sora", name: "スカイ", brand: 0x2F76B5, fill: 0x2F76B5, page: 0xF6FBFF, group: 0xE7F1FA),
        Theme(id: "mikan", name: "オレンジ", brand: 0xA85A15, fill: 0xA85A15, page: 0xFFFBF4, group: 0xFAF0E0),
        Theme(id: "fuji", name: "バイオレット", brand: 0x7659B0, fill: 0x7659B0, page: 0xFBF9FF, group: 0xF0EBFA),
        Theme(id: "kumo", name: "モノ", brand: 0x3A3A3F, fill: 0x3A3A3F, page: 0xFAFAFA, group: 0xF0F0F2),
    ]
    static let dark = [
        Theme(id: "yoru", name: "竹林", brand: 0x62BD97, fill: 0x2F7B5F, page: 0x0C1110, group: 0x090D0C),
        Theme(id: "yozakura", name: "夜桜", brand: 0xF08FAF, fill: 0xA84569, page: 0x160E12, group: 0x110A0D),
        Theme(id: "umi", name: "深海", brand: 0x7DB8EC, fill: 0x2B6CA3, page: 0x0A121B, group: 0x070D14),
        Theme(id: "takibi", name: "焚き火", brand: 0xF0A868, fill: 0xA1541B, page: 0x15100B, group: 0x100C08),
        Theme(id: "budou", name: "藤の花", brand: 0xB9A0F0, fill: 0x6D51A8, page: 0x110E19, group: 0x0C0A12),
        Theme(id: "sumi", name: "墨", brand: 0xD0D0D6, fill: 0x54545C, page: 0x000000, group: 0x000000),
    ]
}

enum AppFont: String, CaseIterable, Identifiable {
    case system, yusei, kosugi, seed, dot, mushin, komorebi, higure

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "システム"
        case .yusei: "油性マジック"
        case .kosugi: "小杉丸ゴシック"
        case .seed: "LINE Seed JP"
        case .dot: "ドットゴシック16"
        case .mushin: "無心"
        case .komorebi: "木漏れ日ゴシック"
        case .higure: "ひぐれゴシック"
        }
    }

    /// 選ぶ画面の見本に出す文。変えたら tools/font-samples.py も実行する
    static let sample = "“Talku” 2人だけの部屋。"

    /// 受け取るファイル。太字があるものは、標準、太字の順
    var files: [String] {
        switch self {
        case .system: []
        case .yusei: ["YuseiMagic-Regular.ttf"]
        case .kosugi: ["KosugiMaru-Regular.ttf"]
        case .seed: ["LINESeedJP-Regular.ttf", "LINESeedJP-Bold.ttf"]
        case .dot: ["DotGothic16-Regular.ttf"]
        case .mushin: ["Mushin.otf"]
        case .komorebi: ["komorebi-gothic-P.ttf"]
        case .higure: ["HigureGothic-Regular.ttf", "HigureGothic-Bold.ttf"]
        }
    }

    /// 文字を出すときの名前。まだ受け取っていなければ nil で、システムのフォントになる
    @MainActor func name(isBold: Bool) -> String? {
        guard self != .system, Fonts.shared.has(self), let file = isBold ? files.last : files.first else { return nil }
        return Fonts.name(file)
    }

    /// 見本だけのフォント。アプリに入っている
    var sampleName: String? { files.first.map { "Sample-\(Fonts.name($0))" } }
}

/// 見た目の設定。この端末だけのもの
@MainActor @Observable
final class Look {
    static let shared = Look()

    /// 選んだテーマ。選ぶまでは、iPhoneのライトとダークに合わせて、それぞれの最初のものになる
    var themeID: String? { didSet { save("look.theme", themeID); apply() } }
    var font: AppFont { didSet { save("look.font", font.rawValue); apply() } }

    private init() {
        let saved = UserDefaults.standard
        themeID = saved.string(forKey: "look.theme") ?? Self.old(saved)
        font = saved.string(forKey: "look.font").flatMap(AppFont.init) ?? .system
    }

    /// ライトとダークを別々に選んでいた頃の設定から、いま見えているものを引き継ぐ
    private static func old(_ saved: UserDefaults) -> String? {
        let mode = saved.string(forKey: "look.mode")
        let isDark = mode == "dark" || mode != "light" && UIScreen.main.traitCollection.userInterfaceStyle == .dark
        let theme = saved.string(forKey: isDark ? "look.dark" : "look.light") ?? (mode == "dark" ? Theme.dark[0].id : mode == "light" ? Theme.light[0].id : nil)
        for key in ["look.mode", "look.light", "look.dark"] { saved.removeObject(forKey: key) }
        saved.set(theme, forKey: "look.theme")
        return theme
    }

    private func save(_ key: String, _ value: String?) { UserDefaults.standard.set(value, forKey: key) }

    var light: Theme { Theme.light.first { $0.id == themeID } ?? Theme.light[0] }
    var dark: Theme { Theme.dark.first { $0.id == themeID } ?? Theme.dark[0] }

    func color(_ part: KeyPath<Theme, UInt32>) -> Color {
        let light = light[keyPath: part], dark = dark[keyPath: part]
        return Color(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? dark : light) })
    }

    /// ウィンドウごと切り替えるので、開いているシートにもすぐ反映される
    func apply() {
        let style: UIUserInterfaceStyle = themeID == nil ? .unspecified : themeID == dark.id ? .dark : .light
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.windows.forEach { $0.overrideUserInterfaceStyle = style }
        }
        let title = font.name(isBold: true).flatMap { UIFont(name: $0, size: 17) }
        UINavigationBar.appearance().titleTextAttributes = title.map { [.font: $0] }
    }
}

@MainActor extension Color {
    static var brand: Color { Look.shared.color(\.brand) }
    /// 白い文字を載せる面に使う色
    static var brandFill: Color { Look.shared.color(\.fill) }
    static var page: Color { Look.shared.color(\.page) }
    static var group: Color { Look.shared.color(\.group) }
}

@MainActor extension Font {
    /// 選んだフォントでの文字。太さを省くと、その大きさの標準
    static func ui(_ style: Font.TextStyle, _ weight: Font.Weight? = nil) -> Font {
        let weight = weight ?? (style == .headline ? .semibold : .regular)
        guard let name = Look.shared.font.name(isBold: isBold(weight)) else { return .system(style).weight(weight) }
        let size: CGFloat = switch style {
        case .largeTitle: 34
        case .title: 28
        case .title2: 22
        case .title3: 20
        case .callout: 16
        case .subheadline: 15
        case .footnote: 13
        case .caption: 12
        case .caption2: 11
        default: 17
        }
        return .custom(name, size: size, relativeTo: style)
    }

    static func ui(size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        guard let name = Look.shared.font.name(isBold: isBold(weight)) else { return .system(size: size, weight: weight) }
        return .custom(name, fixedSize: size)
    }

    private static func isBold(_ weight: Font.Weight) -> Bool { [.semibold, .bold, .heavy, .black].contains(weight) }
}

extension View {
    /// 設定やシートの、まとまりの後ろの色
    func formLook() -> some View { scrollContentBackground(.hidden).background(Color.group) }
}
