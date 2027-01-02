import CoreImage
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

/// 写真やファイルの置き場所。送り終わるまでは消えない所に、そのあとはいつでも取り直せるのでキャッシュに置く
@MainActor enum Files {
    static let limit = 30_000_000

    private static let images = NSCache<NSString, UIImage>()
    private static var loading: [String: Task<URL?, Never>] = [:]
    private static var waitingFolder: URL { URL.applicationSupportDirectory.appending(path: "waiting", directoryHint: .isDirectory) }
    static var cacheFolder: URL { URL.cachesDirectory.appending(path: "files", directoryHint: .isDirectory) }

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

    /// 取り直せるもの。リンク先の絵など
    static func put(_ data: Data, _ key: String) { write(data, cacheFolder, key) }

    static func load(_ key: String) async -> URL? {
        // サーバーから来た名前なので、置き場所の外を指さないことを確かめる
        let isLink = key.wholeMatch(of: #/link-[0-9a-f]+/#) != nil
        guard UUID(uuidString: key) != nil || key.hasPrefix("demo") || isLink else { return nil }
        for folder in [waitingFolder, cacheFolder] {
            let url = folder.appending(path: key)
            if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }
        }
        if isLink { return nil }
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

    /// 取り直せるものの大きさ
    nonisolated static func cacheSize() async -> Int {
        await Task.detached {
            var total = 0
            for case let url as URL in FileManager.default.enumerator(at: URL.cachesDirectory, includingPropertiesForKeys: [.fileSizeKey])?.allObjects ?? [] {
                total += (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            }
            return total
        }.value
    }

    static func clearCache() {
        try? FileManager.default.removeItem(at: cacheFolder)
        URLCache.shared.removeAllCachedResponses()
        images.removeAllObjects()
        Links.shared.clear()
    }

    /// 紐付けが終わったときに、全部消す
    static func wipe() {
        clearCache()
        try? FileManager.default.removeItem(at: waitingFolder)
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

    /// 送る前に、設定した細かさへ縮める。位置情報などの付加情報も落ちる
    nonisolated static func photo(_ data: Data, _ quality: Prefs.Quality) async -> (data: Data, size: CGSize)? {
        await Task.detached(priority: .userInitiated) { () -> (data: Data, size: CGSize)? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = shrink(source, quality.pixel),
                  let small = encode(image, quality.detail) else { return nil }
            return (small, CGSize(width: image.width, height: image.height))
        }.value
    }

    /// HEICは、同じ見た目のJPEGの半分くらいで済む。作れない端末では、JPEGにする
    nonisolated private static func encode(_ image: CGImage, _ detail: CGFloat) -> Data? {
        let data = NSMutableData()
        if let out = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: detail] as CFDictionary)
            if CGImageDestinationFinalize(out), size(of: data as Data) != nil { return data as Data }
        }
        return UIImage(cgImage: image).jpegData(compressionQuality: min(0.9, detail + 0.14))
    }

    /// 写真として読めるときだけ、その大きさを返す
    nonisolated private static func size(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = about[kCGImagePropertyPixelWidth] as? CGFloat, let height = about[kCGImagePropertyPixelHeight] as? CGFloat, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }

    /// サーバーに伝える、写真の種類
    nonisolated static func photoType(_ data: Data) -> String { data.dropFirst(4).prefix(4).elementsEqual("ftyp".utf8) ? "image/heic" : "image/jpeg" }

    // MARK: 昔の写真

    /// 昔の写真を小さくしたもの。軽くならないなら nil
    nonisolated static func shrunk(_ data: Data) async -> Data? {
        await Task.detached(priority: .utility) { () -> Data? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = shrink(source, 1280), let small = encode(image, 0.5),
                  size(of: small) != nil, small.count < data.count * 8 / 10 else { return nil }
            return small
        }.value
    }

    /// この端末に残っているもの
    static func kept(_ key: String) -> Data? { try? Data(contentsOf: cacheFolder.appending(path: key)) }

    /// 残っていれば、小さくしたものに置き換える
    static func replace(_ key: String, _ data: Data) {
        let url = cacheFolder.appending(path: key)
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { try? data.write(to: url, options: .atomic) }
    }

    /// 背景を抜き、余白を落として、正方形に収める。もともと透けている画像は、そのまま使う
    nonisolated static func sticker(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = shrink(source, 1024) else { return nil }
            let isClear = content(of: image).isClear
            let art = isClear ? image : cutOut(image) ?? image
            let box = content(of: art).box
            guard let trimmed = box.isEmpty ? art : art.cropping(to: box) else { return nil }
            let side: CGFloat = 512, margin: CGFloat = 10, format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let scale = (side - margin * 2) / CGFloat(max(trimmed.width, trimmed.height))
            let size = CGSize(width: CGFloat(trimmed.width) * scale, height: CGFloat(trimmed.height) * scale)
            return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { _ in
                UIImage(cgImage: trimmed).draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
            }
        }.value
    }

    /// 写っているものだけを切り抜く。見つからなければ nil
    nonisolated private static func cutOut(_ image: CGImage) -> CGImage? {
        let request = VNGenerateForegroundInstanceMaskRequest(), handler = VNImageRequestHandler(cgImage: image)
        guard (try? handler.perform([request])) != nil, let found = request.results?.first, !found.allInstances.isEmpty,
              let buffer = try? found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false) else { return nil }
        let picture = CIImage(cvPixelBuffer: buffer)
        return CIContext().createCGImage(picture, from: picture.extent)
    }

    /// 透けていない所の範囲と、透けた所があるかどうか
    nonisolated private static func content(of image: CGImage) -> (box: CGRect, isClear: Bool) {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard isDrawn else { return (.zero, false) }
        var left = width, right = -1, top = height, bottom = -1, clear = 0
        for y in 0..<height {
            for x in 0..<width {
                if pixels[(y * width + x) * 4 + 3] < 16 { clear += 1; continue }
                left = min(left, x)
                right = max(right, x)
                top = min(top, y)
                bottom = max(bottom, y)
            }
        }
        guard right >= left, bottom >= top else { return (.zero, true) }
        return (CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1), clear * 50 > width * height)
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
