import AVFoundation

public final class VideoPoster: Sendable {
    public let image: CGImage
    public let duration: Double

    init(image: CGImage, duration: Double) {
        self.image = image
        self.duration = duration
    }
}

public enum FilmSample {
    public static let strip = [1, 4, 7, 10, 13]

    public static func index(at fraction: Double) -> Int {
        guard fraction.isFinite else { return 7 }
        return min(14, max(0, Int(min(1, max(0, fraction)) * 15)))
    }

    public static func seconds(_ index: Int, duration: Double) -> Double {
        duration * (Double(min(14, max(0, index))) + 0.5) / 15
    }
}

public actor VideoReader {
    public static let shared = VideoReader()
    private let cache = NSCache<NSString, VideoPoster>()
    private var generating = 0

    public init() {
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    public func load(_ file: URL, sample: Int? = nil) async throws -> VideoPoster {
        try Task.checkCancellation()
        guard file.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let info = try FileManager.default.attributesOfItem(atPath: file.path)
        let stamp = (info[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        let bytes = (info[.size] as? NSNumber)?.int64Value ?? 0
        let key = "\(sample.map(String.init) ?? "poster"):\(stamp):\(bytes):\(file.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }

        // 画面外になった要求は待機中も取り消せる。同時に開く動画は最大 3 件。
        while generating >= 3 { try await Task.sleep(for: .milliseconds(24)) }
        try Task.checkCancellation()
        if let cached = cache.object(forKey: key) { return cached }
        generating += 1
        defer { generating -= 1 }
        let poster = try await Self.decode(file, sample: sample)
        cache.setObject(poster, forKey: key, cost: poster.image.bytesPerRow * poster.image.height)
        return poster
    }

    private static func decode(_ file: URL, sample: Int?) async throws -> VideoPoster {
        let asset = AVURLAsset(url: file)
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        let request = FrameRequest(asset: asset, precise: sample != nil)
        let moment = sample.map { FilmSample.seconds($0, duration: seconds) } ?? min(1, seconds * 0.25)
        let time = CMTime(seconds: moment, preferredTimescale: 60_000)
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

    init(asset: AVAsset, precise: Bool) {
        generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        let size = precise ? 320 : 600
        generator.maximumSize = CGSize(width: size, height: size)
        if precise {
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
        }
    }
}
