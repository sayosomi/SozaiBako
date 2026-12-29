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
    public var missingSource = false
    public var takeMark: TakeMark?
    public var shorterThan: Int?
    public var workFilter: WorkFilter?
    public var usage: UsageFilter?
    public var needsLicense: Bool?
    public var uncheckedPlatform: Platform?

    public init() {}

    public func results(in items: [Asset]) -> [Asset] {
        if self == Self() && items.first?.library != .works { return items }
        let terms = text.split(whereSeparator: \.isWhitespace)
        return items.filter { item in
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
            if let shorterThan {
                guard let seconds = item.take?.duration, seconds < Double(shorterThan) else { return false }
            }
            if missingSource && !item.source.isEmpty { return false }
            if favoritesOnly && !item.favorite { return false }
            let media = MediaType(item.file)
            if let type, type != media { return false }
            if terms.isEmpty { return true }
            var words = [item.file.lastPathComponent, media.name, item.title, item.tags,
                         item.author, item.source, item.acquired, item.note]
            if let work = item.work {
                words += [work.name, work.memo, work.project]
                words += item.versions.flatMap { [$0.name, $0.video.lastPathComponent] }
            }
            if let take = item.take { words += [take.label.name, take.label.note] }
            return terms.allSatisfy { term in
                words.contains { $0.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil }
            }
        }
    }
}
