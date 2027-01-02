import ImageIO
import UIKit

/// 顔写真。一度取ってきたものは端末に残す
@MainActor enum Faces {
    private static let cache = NSCache<NSString, UIImage>()
    private static var folder: URL { URL.cachesDirectory.appending(path: "faces", directoryHint: .isDirectory) }

    static func cached(_ hash: String) -> UIImage? { cache.object(forKey: hash as NSString) }

    static func put(_ image: UIImage, _ hash: String) { cache.setObject(image, forKey: hash as NSString) }

    static func wipe() {
        cache.removeAllObjects()
        try? FileManager.default.removeItem(at: folder)
    }

    static func load(_ hash: String) async -> UIImage? {
        if let hit = cached(hash) { return hit }
        let file = folder.appending(path: hash)
        if let data = try? Data(contentsOf: file), let image = UIImage(data: data) {
            put(image, hash)
            return image
        }
        guard let url = Store.shared.photoURL(hash), let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, let image = UIImage(data: data) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file)
        put(image, hash)
        return image
    }

    /// 真ん中を正方形に切り抜いて、480pxのJPEGにする。位置情報などの付加情報も落ちる
    nonisolated static func square(_ data: Data) async -> Data? {
        await Task.detached(priority: .userInitiated) { () -> Data? in
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 1200,
                  ] as CFDictionary) else { return nil }
            let side = min(image.width, image.height)
            guard let cut = image.cropping(to: CGRect(x: (image.width - side) / 2, y: (image.height - side) / 2, width: side, height: side)) else { return nil }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let size = CGSize(width: 480, height: 480)
            return UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.8) { _ in
                UIImage(cgImage: cut).draw(in: CGRect(origin: .zero, size: size))
            }
        }.value
    }
}
