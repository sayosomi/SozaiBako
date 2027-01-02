import AppKit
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
        let image: CGImage
        if file.pathExtension.lowercased() == "svg" {
            image = try Self.renderSVG(file, limit: size.rawValue)
        } else {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { throw CocoaError(.fileReadCorruptFile) }
            image = thumbnail
        }

        try Task.checkCancellation()
        if size == .thumbnail {
            cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        }
        return image
    }

    // ImageIO でサムネイルを取得できない SVG は AppKit で表示サイズに描画する。
    private static func renderSVG(_ file: URL, limit: Int) throws -> CGImage {
        guard let vector = NSImage(data: try Data(contentsOf: file)),
              vector.size.width.isFinite, vector.size.height.isFinite,
              vector.size.width > 0, vector.size.height > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let edge = max(vector.size.width, vector.size.height)
        let width = max(1, Int((vector.size.width / edge * CGFloat(limit)).rounded()))
        let height = max(1, Int((vector.size.height / edge * CGFloat(limit)).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw CocoaError(.fileReadCorruptFile) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        vector.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }
}
