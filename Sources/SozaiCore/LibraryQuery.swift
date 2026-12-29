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

    public init() {}

    public func results(in items: [Asset]) -> [Asset] {
        if self == Self() { return items }
        let terms = text.split(whereSeparator: \.isWhitespace)
        return items.filter { item in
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
            if let take = item.take { words += [take.label.name, take.label.note] }
            return terms.allSatisfy { term in
                words.contains { $0.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil }
            }
        }
    }
}
