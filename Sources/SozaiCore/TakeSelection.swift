import Foundation

public enum TakeMark: String, Codable, CaseIterable, Sendable {
    case blank = "印なし", rejected = "NG のみ", excludingRejected = "NG を除く"

    public func matches(_ item: Asset) -> Bool {
        guard let take = item.take else { return false }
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

    public init(_ items: [Asset]) {
        count = items.count
        let known = items.compactMap(\.take?.duration)
        duration = known.reduce(0, +)
        unknown = count - known.count
    }

    public var label: String {
        let total = unknown == count ? "時間不明" : MediaTime.label(duration)
        let extra = unknown > 0 && unknown < count ? " ＋ 不明 \(unknown) 本" : ""
        return "\(count) 本  ·  \(total)" + extra
    }
}
