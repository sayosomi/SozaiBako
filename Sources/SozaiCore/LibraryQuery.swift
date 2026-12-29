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

public struct LibraryQuery: Equatable, Sendable {
    public var text = ""
    public var type: MediaType?
    public var favoritesOnly = false

    public init() {}

    public func results(in items: [Asset]) -> [Asset] {
        if self == Self() { return items }
        let terms = text.split(whereSeparator: \.isWhitespace)
        return items.filter { item in
            if favoritesOnly && !item.favorite { return false }
            let media = MediaType(item.file)
            if let type, type != media { return false }
            if terms.isEmpty { return true }
            // 表示名は拡張子を除いたファイル名。日本語の濁点は区別する。
            let name = item.file.lastPathComponent
            return terms.allSatisfy { term in
                name.range(of: term, options: [.caseInsensitive, .widthInsensitive]) != nil ||
                media.name.contains(term)
            }
        }
    }
}
