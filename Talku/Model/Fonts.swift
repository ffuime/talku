import CoreText
import SwiftUI

/// 選べるフォント。アプリを小さく保つため、本体はサーバーに置き、選ばれたものだけを端末に残す
@MainActor @Observable
final class Fonts {
    static let shared = Fonts()

    /// 受け取っている途中のもの
    private(set) var loading: Set<AppFont> = []
    /// 使えるようになったファイル
    private var ready: Set<String> = []

    private static let folder = URL.applicationSupportDirectory.appending(path: "fonts", directoryHint: .isDirectory)
    private static var server: URL {
        #if DEBUG
        if let text = UserDefaults.standard.string(forKey: "fonts"), let url = URL(string: text) { return url }
        #endif
        return Store.server
    }

    private init() {
        for file in (try? FileManager.default.contentsOfDirectory(atPath: Self.folder.path(percentEncoded: false))) ?? [] { use(file) }
    }

    nonisolated static func name(_ file: String) -> String { (file as NSString).deletingPathExtension }

    func has(_ font: AppFont) -> Bool { ready.isSuperset(of: font.files) }

    /// 足りないファイルを受け取る。使えるようになったら true
    func get(_ font: AppFont) async -> Bool {
        if has(font) { return true }
        guard loading.insert(font).inserted else { return false }
        defer { loading.remove(font) }
        var folder = Self.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // また受け取れるので、バックアップには入れない
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        let missing = font.files.filter { !ready.contains($0) }, server = Self.server, place = folder
        let isDone = await withTaskGroup(of: Bool.self) { group in
            for file in missing { group.addTask { await Self.download(file, from: server, to: place) } }
            return await group.reduce(true) { $0 && $1 }
        }
        guard isDone else { return false }
        for file in missing { use(file) }
        return has(font)
    }

    nonisolated private static func download(_ file: String, from server: URL, to folder: URL) async -> Bool {
        guard let (temporary, response) = try? await URLSession.shared.download(from: server.appending(path: "fonts/\(file)")) else { return false }
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return false }
        let target = folder.appending(path: file)
        try? FileManager.default.removeItem(at: target)
        return (try? FileManager.default.moveItem(at: temporary, to: target)) != nil
    }

    /// 読めないファイルは消して、次に受け取り直す
    private func use(_ file: String) {
        let url = Self.folder.appending(path: file)
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        if UIFont(name: Self.name(file), size: 12) != nil { ready.insert(file) } else { try? FileManager.default.removeItem(at: url) }
    }
}
