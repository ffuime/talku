import ImageIO
import UIKit

/// 写真やファイルの置き場所。送り終わるまでは消えない所に、そのあとはいつでも取り直せるのでキャッシュに置く
@MainActor enum Files {
    static let limit = 30_000_000

    private static let images = NSCache<NSString, UIImage>()
    private static var loading: [String: Task<URL?, Never>] = [:]
    private static var waitingFolder: URL { URL.applicationSupportDirectory.appending(path: "waiting", directoryHint: .isDirectory) }
    private static var cacheFolder: URL { URL.cachesDirectory.appending(path: "files", directoryHint: .isDirectory) }

    /// これから送るもの
    static func keep(_ data: Data, _ key: String) { write(data, waitingFolder, key) }

    static func pending(_ key: String) -> Data? { try? Data(contentsOf: waitingFolder.appending(path: key)) }

    /// 送り終わった
    static func settle(_ key: String) {
        try? FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
        try? FileManager.default.moveItem(at: waitingFolder.appending(path: key), to: cacheFolder.appending(path: key))
    }

    private static func write(_ data: Data, _ folder: URL, _ key: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: folder.appending(path: key))
    }

    static func load(_ key: String) async -> URL? {
        // サーバーから来た名前なので、置き場所の外を指さないことを確かめる
        guard UUID(uuidString: key) != nil || key.hasPrefix("demo") else { return nil }
        for folder in [waitingFolder, cacheFolder] {
            let url = folder.appending(path: key)
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }
        }
        if let task = loading[key] { return await task.value }
        let task = Task { () -> URL? in
            guard let data = await Store.shared.download(key) else { return nil }
            write(data, cacheFolder, key)
            return cacheFolder.appending(path: key)
        }
        loading[key] = task
        defer { loading[key] = nil }
        return await task.value
    }

    static func cached(_ key: String, _ maxPixel: CGFloat) -> UIImage? { images.object(forKey: "\(key)@\(Int(maxPixel))" as NSString) }

    static func image(_ key: String, maxPixel: CGFloat) async -> UIImage? {
        if let hit = cached(key, maxPixel) { return hit }
        guard let url = await load(key) else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return shrink(source, maxPixel).map { UIImage(cgImage: $0) }
        }.value
        if let image { images.setObject(image, forKey: "\(key)@\(Int(maxPixel))" as NSString) }
        return image
    }

    /// 送る前に長辺2048pxのJPEGへ縮める。位置情報などの付加情報も落ちる
    nonisolated static func photo(_ data: Data) async -> (data: Data, size: CGSize)? {
        await Task.detached(priority: .userInitiated) { () -> (data: Data, size: CGSize)? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = shrink(source, 2048),
                  let jpeg = UIImage(cgImage: image).jpegData(compressionQuality: 0.82) else { return nil }
            return (jpeg, CGSize(width: image.width, height: image.height))
        }.value
    }

    /// スタンプは、透けた所を残したいのでPNGにする
    nonisolated static func sticker(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = shrink(source, 512) else { return nil }
            return UIImage(cgImage: image).pngData()
        }.value
    }

    nonisolated private static func shrink(_ source: CGImageSource, _ maxPixel: CGFloat) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary)
    }

    #if DEBUG
    static func demo(_ image: UIImage, _ key: String) { if let data = image.pngData() { write(data, cacheFolder, key) } }
    #endif
}
