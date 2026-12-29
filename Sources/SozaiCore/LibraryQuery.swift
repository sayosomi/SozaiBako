import Foundation

public extension MediaType {
    var name: String {
        switch self {
        case .image: "画像"
        case .audio: "音声"
        case .video: "動画"
        case .timeline: "タイムライン"
        case .other: "その他"
        }
    }
}

public struct LibraryQuery: Equatable, Codable, Sendable {
    public var text = ""
    public var type: MediaType?
    public var favoritesOnly = false
    public var inbox: InboxFilter?
    public var missingSource = false
    public var takeMark: TakeMark?
    public var atLeast: Double?
    public var shorterThan: Double?
    public var resolutions: Set<VideoResolution>?
    public var sort: LibrarySort?
    public var hasLengthFilter: Bool { atLeast != nil || shorterThan != nil }
    public var needsDuration: Bool { hasLengthFilter || sort?.byLength == true }
    public var workFilter: WorkFilter?
    public var usage: UsageFilter?
    public var needsLicense: Bool?
    public var uncheckedPlatform: Platform?

    public init() {}

    public func results(in items: [Asset], durations: [Int64: Double] = [:]) -> [Asset] {
        if self == Self() && items.first?.library != .works { return items }
        // 一覧の「1920 × 1080」を貼り付けても、縦横を別々の検索語に分けない。
        let search = items.first?.library == .footage && !text.isEmpty
            ? text.replacingOccurrences(of: #"(?<=\d)\s*[×xXｘＸ]\s*(?=\d)"#, with: "x", options: .regularExpression)
            : text
        let terms = search.split(whereSeparator: \.isWhitespace)
        func duration(_ item: Asset) -> Double? { item.take?.duration ?? durations[item.id] }
        let matches = items.filter { item in
            if item.library == .works {
                if let workFilter {
                    if !workFilter.matches(item) { return false }
                } else if item.work == nil { return false }
            }
            if needsLicense == true && item.reviewState == .checked { return false }
            if let uncheckedPlatform, !item.versions.contains(where: {
                $0.checks[uncheckedPlatform]?.needsReview == true
            }) { return false }
            if let usage, !usage.matches(item) { return false }
            if let takeMark, !takeMark.matches(item) { return false }
            if let resolutions, !resolutions.contains(item.take?.resolution ?? .unknown) { return false }
            if hasLengthFilter {
                guard let seconds = duration(item) else { return false }
                if let atLeast, seconds < atLeast { return false }
                if let shorterThan, seconds >= shorterThan { return false }
            }
            if let inbox, !inbox.matches(item) { return false }
            if missingSource && !item.source.isEmpty { return false }
            if favoritesOnly && !item.favorite { return false }
            let media = item.media
            if let type, type != media { return false }
            if terms.isEmpty { return true }
            var words = [item.filename, media.name, item.title, item.tags,
                         item.author, item.source, item.acquired, item.note]
            if let work = item.work {
                words += [work.name, work.memo, work.project]
                words += item.versions.flatMap { [$0.name, $0.video.lastPathComponent] }
            }
            if let take = item.take {
                words += [take.label.name, take.label.note]
                words += (take.resolution ?? .unknown).terms
            }
            return terms.allSatisfy { term in
                words.contains { !$0.isEmpty && $0.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil }
            }
        }
        guard let sort else { return matches }
        func key(_ item: Asset) -> Double? {
            sort.byLength ? duration(item) : item.take?.resolution?.pixels
        }
        // 同じ値は標準順のまま。不明な項目は両方向とも末尾。
        return matches.sorted { left, right in
            guard let a = key(left) else { return false }
            guard let b = key(right) else { return true }
            return sort.ascending ? a < b : a > b
        }
    }
}
