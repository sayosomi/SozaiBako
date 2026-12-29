import AVFoundation

public final class VideoPoster: Sendable {
    public let image: CGImage
    public let duration: Double

    init(image: CGImage, duration: Double) {
        self.image = image
        self.duration = duration
    }
}

public actor VideoReader {
    public static let shared = VideoReader()
    private let cache = NSCache<NSString, VideoPoster>()

    public init() {
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    public func load(_ file: URL) async throws -> VideoPoster {
        try Task.checkCancellation()
        guard file.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let info = try FileManager.default.attributesOfItem(atPath: file.path)
        let stamp = (info[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let bytes = (info[.size] as? NSNumber)?.int64Value ?? 0
        let key = "\(stamp):\(bytes):\(file.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        let poster = try await Self.decode(file)
        cache.setObject(poster, forKey: key, cost: poster.image.bytesPerRow * poster.image.height)
        return poster
    }

    private static func decode(_ file: URL) async throws -> VideoPoster {
        let asset = AVURLAsset(url: file)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        let request = FrameRequest(asset: asset)
        let time = CMTime(seconds: min(1, seconds * 0.25), preferredTimescale: 600)
        let frame = try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await request.generator.image(at: time).image
        } onCancel: {
            request.generator.cancelAllCGImageGeneration()
        }
        try Task.checkCancellation()
        return VideoPoster(image: frame, duration: seconds)
    }
}

/// 1 要求専用。初期化後は設定を書き換えず、画像生成中にほかのタスクから行う操作は中止だけ。
private final class FrameRequest: @unchecked Sendable {
    let generator: AVAssetImageGenerator

    init(asset: AVAsset) {
        generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 600, height: 600)
    }
}
