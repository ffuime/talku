import ActivityKit
import AppIntents
import Foundation

/// いまの状況。アプリとライブアクティビティの両方で使う
enum StatusKind: String, Codable, CaseIterable, Identifiable {
    case bath, move, meal, study, free, other

    var id: String { rawValue }
    var title: String {
        switch self {
        case .bath: "お風呂"
        case .move: "移動"
        case .meal: "ごはん"
        case .study: "勉強"
        case .free: "ひま"
        case .other: "その他"
        }
    }

    var icon: String {
        switch self {
        case .bath: "bath"
        case .move: "bike"
        case .meal: "utensils"
        case .study: "notebook"
        case .free: "coffee"
        case .other: "shapes"
        }
    }
}

struct StatusAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {}

    let id: String
    let kind: StatusKind
    let label: String?
    let start: Date

    var title: String { label ?? kind.title }
}

/// 終了ボタン。LiveActivityIntent はアプリ側で動くので、そのまま相手に知らせられる
struct EndStatusIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "状況を終了"
    static let isDiscoverable = false

    @Parameter(title: "ID") var id: String

    init() {}
    init(id: String) { self.id = id }

    @MainActor func perform() async throws -> some IntentResult {
        await StatusEnd.run?(id)
        return .result()
    }
}

/// アプリの起動時に中身を入れる。ウィジェット側では空のまま
@MainActor enum StatusEnd {
    static var run: ((String) async -> Void)?
}
