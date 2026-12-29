import AVFoundation

public struct VideoResolution: Hashable, Codable, Sendable {
    public let width: Int
    public let height: Int

    // 未取得のテイクは台帳では nil のまま。検索で「不明」を選ぶ場合だけこの値を使う。
    public static let unknown = Self(width: 0, height: 0)
    public var label: String { self == .unknown ? "解像度不明" : "\(width) × \(height)" }
    public var portrait: Bool { height > width }
    var pixels: Double { Double(width) * Double(height) }

    static func read(_ track: AVAssetTrack) async throws -> Self {
        let (size, transform) = try await track.load(.naturalSize, .preferredTransform)
        let rect = CGRect(origin: .zero, size: size).applying(transform)
        guard rect.width >= 1, rect.height >= 1, rect.width < 1_000_000, rect.height < 1_000_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return Self(width: Int(rect.width.rounded()), height: Int(rect.height.rounded()))
    }

    public var standardName: String? {
        switch (max(width, height), min(width, height)) {
        case (3840, 2160), (4096, 2160): "4K"
        case (1920, 1080): "フルHD"
        case (1280, 720): "HD"
        default: nil
        }
    }

    var terms: [String] {
        guard self != .unknown else { return [label] }
        var names = ["\(width)x\(height)", label]
        if let standardName { names.append(standardName) }
        if standardName == "フルHD" { names.append("FHD") }
        return names
    }
}

public extension LibraryQuery {
    var selectedSizes: [VideoResolution] { orderedSizes(resolutions ?? []) }

    private func orderedSizes(_ sizes: Set<VideoResolution>) -> [VideoResolution] {
        sizes.sorted { left, right in
            left.pixels == right.pixels ? left.width > right.width : left.pixels > right.pixels
        }
    }

    mutating func toggleSize(_ size: VideoResolution) {
        var sizes = resolutions ?? []
        if !sizes.insert(size).inserted { sizes.remove(size) }
        resolutions = sizes.isEmpty ? nil : sizes
    }

    // 自分以外の条件下での件数を一度の絞り込みで計算。現在 0 本の保存条件も解除できる。
    func sizeOptions(in items: [Asset]) -> [(size: VideoResolution, count: Int)] {
        var base = self
        base.resolutions = nil
        base.sort = nil
        var counts = [VideoResolution: Int]()
        for item in base.results(in: items) {
            counts[item.take?.resolution ?? .unknown, default: 0] += 1
        }
        let choices = Set(items.map { $0.take?.resolution ?? .unknown }).union(resolutions ?? [])
        return orderedSizes(choices).map { ($0, counts[$0, default: 0]) }
    }
}
