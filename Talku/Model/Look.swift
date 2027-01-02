import SwiftUI

/// 配色。明るいものと暗いものを6つずつ
struct Theme: Identifiable {
    let id: String
    let name: String
    /// 文字やアイコンに使う色
    let brand: UInt32
    /// 白い文字を載せる面の色
    let fill: UInt32
    /// 自分の吹き出しと、その文字
    let bubble: UInt32, ink: UInt32
    let page: UInt32
    /// 設定などで、まとまりの後ろに敷く色
    let group: UInt32

    static let light = [
        Theme(id: "mori", name: "フォレスト", brand: 0x3F8469, fill: 0x5A9F84, bubble: 0xCBE6DA, ink: 0x1E3D31, page: 0xFFFFFF, group: 0xF3F7F5),
        Theme(id: "sakura", name: "さくら", brand: 0xB85878, fill: 0xD07894, bubble: 0xF8D7E1, ink: 0x4D2431, page: 0xFFFAFB, group: 0xFCF0F4),
        Theme(id: "sora", name: "スカイ", brand: 0x437FB3, fill: 0x6497C5, bubble: 0xD0E5F6, ink: 0x1E3850, page: 0xF9FCFF, group: 0xEDF5FB),
        Theme(id: "mikan", name: "オレンジ", brand: 0xA96A30, fill: 0xC58548, bubble: 0xF9E1C6, ink: 0x4A2F16, page: 0xFFFCF7, group: 0xFBF4E9),
        Theme(id: "fuji", name: "バイオレット", brand: 0x7F69B0, fill: 0x9B87C8, bubble: 0xE2D9F5, ink: 0x352A4F, page: 0xFCFBFF, group: 0xF4F0FB),
        Theme(id: "kumo", name: "モノ", brand: 0x55555C, fill: 0x808088, bubble: 0xCBCBD3, ink: 0x2A2A2E, page: 0xFBFBFB, group: 0xF3F3F5),
    ]
    static let dark = [
        Theme(id: "yoru", name: "竹林", brand: 0x8CCBB1, fill: 0x4B8770, bubble: 0x2C4F42, ink: 0xDDF0E8, page: 0x101614, group: 0x0C110F),
        Theme(id: "yozakura", name: "夜桜", brand: 0xEFAAC0, fill: 0xA8657E, bubble: 0x5C3646, ink: 0xFBE3EA, page: 0x191216, group: 0x140D10),
        Theme(id: "umi", name: "深海", brand: 0x9CC6EA, fill: 0x527FA6, bubble: 0x2D4760, ink: 0xDEECF8, page: 0x0F161E, group: 0x0B1117),
        Theme(id: "takibi", name: "焚き火", brand: 0xEDBB8D, fill: 0xA06F44, bubble: 0x5A4029, ink: 0xFAE8D6, page: 0x18130E, group: 0x120E0A),
        Theme(id: "budou", name: "藤の花", brand: 0xC7B6EF, fill: 0x7F6CAD, bubble: 0x473C66, ink: 0xEAE3FA, page: 0x14111B, group: 0x0F0D15),
        Theme(id: "sumi", name: "墨", brand: 0xCFCFD5, fill: 0x6C6C74, bubble: 0x494951, ink: 0xEDEDF0, page: 0x000000, group: 0x000000),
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
    /// テーマの、自分の吹き出し
    static var themeBubble: Color { Look.shared.color(\.bubble) }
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
