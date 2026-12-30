import Foundation

public enum TakeMark: String, Codable, CaseIterable, Sendable {
    case blank = "印なし", rejected = "NG のみ", excludingRejected = "NG を除く"

    public func matches(_ item: Asset) -> Bool {
        guard item.media == .video, let take = item.take else { return false }
        switch self {
        case .blank: return !item.favorite && !take.rejected
        case .rejected: return take.rejected
        case .excludingRejected: return !take.rejected
        }
    }
}

public struct TakeSummary: Equatable, Sendable {
    public let count: Int
    public let duration: Double
    public let unknown: Int
    public let photoCount: Int
    public let videoCount: Int

    public init(_ items: [Asset]) {
        count = items.count
        photoCount = items.filter { $0.media == .image }.count
        videoCount = count - photoCount
        let known = items.filter { $0.media != .image }.compactMap(\.take?.duration)
        duration = known.reduce(0, +)
        unknown = videoCount - known.count
    }

    public var label: String {
        if photoCount > 0 && videoCount == 0 { return "\(photoCount) 枚" }
        let total = unknown == videoCount ? "時間不明" : MediaTime.label(duration)
        let extra = unknown > 0 && unknown < videoCount ? " ＋ 不明 \(unknown) 本" : ""
        let photos = photoCount > 0 ? "  ·  \(photoCount) 枚" : ""
        return "\(videoCount) 本  ·  \(total)" + extra + photos
    }
}
