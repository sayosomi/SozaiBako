import Foundation
import ImageIO

/// LazyVGrid の表示要求からだけ呼ぶ。画面外に移った未処理の要求は破棄する。
public actor ImageReader {
    public static let shared = ImageReader()
    private let cache = NSCache<NSString, CGImage>()

    public init() {
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    public enum Size: Int, Sendable {
        case thumbnail = 420
        case expanded = 4096
    }

    public func load(_ file: URL, size: Size, requireCanonical: Bool = false) throws -> CGImage {
        try Task.checkCancellation()
        guard file.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        guard !requireCanonical || OriginalFiles.readableCanonical(file) else { throw CocoaError(.fileReadUnknown) }
        let path = file.path
        let info = try FileManager.default.attributesOfItem(atPath: path)
        let stamp = (info[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let bytes = (info[.size] as? NSNumber)?.int64Value ?? 0
        let key = "\(stamp):\(bytes):\(path)" as NSString
        if size == .thumbnail, let hit = cache.object(forKey: key) { return hit }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: size.rawValue
        ]
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }

        try Task.checkCancellation()
        if size == .thumbnail {
            cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        }
        return image
    }
}
