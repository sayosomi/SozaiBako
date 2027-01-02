import Foundation

public struct SearchCompletion: Sendable {
    public let label: String
    public let expression: String
}

public struct SearchTags: Sendable {
    fileprivate let values: [(String, Int)]

    public init(_ assets: [Asset]) {
        var counts = [String: Int]()
        for item in assets where !item.tags.isEmpty {
            for tag in Set(item.tagList) { counts[tag, default: 0] += 1 }
        }
        values = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
    }
}

public extension LibraryQuery {
    // 末尾の入力だけを補う。引用中、またはすでに値を確定して空白を入れた場合は補わない。
    func completions(in library: Library = .materials, tags: () -> SearchTags) -> [SearchCompletion] {
        let input = expression
        let end = input.lastIndex { $0.isWhitespace || "(&|".contains($0) }
        var start = end.map { input.index(after: $0) } ?? input.startIndex
        if input[start...].first == "-" { start = input.index(after: start) }
        let prefix = String(input[..<start])
        let token = String(input[start...]).lowercased()
        guard !token.isEmpty, !token.contains("\""), prefix.filter({ $0 == "\"" }).count.isMultiple(of: 2) else { return [] }
        guard let colon = token.firstIndex(of: ":") else {
            return SearchPredicate.fields.filter {
                $0.hasPrefix(token) && ($0 != "speech" || library == .materials)
            }.map {
                SearchCompletion(label: $0 + ":", expression: prefix + $0 + ":")
            }
        }
        let key = String(token[..<colon])
        var value = String(token[token.index(after: colon)...])
        let exact = value.hasPrefix("=")
        if exact { value.removeFirst() }
        let head = key + (exact ? ":=" : ":")
        if key == "tag" {
            return tags().values.lazy.filter {
                value.isEmpty || $0.0.localizedCaseInsensitiveContains(value)
            }.prefix(12).map { tag, count in
                let quoted = tag.contains { $0.isWhitespace || "\"()&|".contains($0) } || tag.first == "="
                let term = head + (quoted ? SearchParser.quoted(tag) : tag)
                return SearchCompletion(label: "\(term)  \(count)件", expression: prefix + term + " ")
            }
        }
        let options: [String]
        switch key {
        case "creditrequired": options = ["yes", "no"]
        case "type": options = ["image", "audio", "video", "timeline", "project", "other"]
        case "is": options = SearchState.allCases.filter { $0.available(in: library) }.map(\.rawValue)
        case "has":
            options = SearchPredicate.metadataPresence.filter {
                library == .materials || MaterialField(rawValue: $0)?.materialsOnly != true
            } + CompanionRole.allCases.filter { $0.available(in: library) }.map(\.rawValue)
        case "companion": options = CompanionFilter.allCases.filter { $0.role == nil && $0.available(in: library) }.map(\.rawValue)
        case "platform": options = library == .works ? SearchPredicate.platforms.keys.sorted() : []
        case "duration": options = ["<3s", "<15s", "1m..3m"]
        case "resolution": options = ["4K", "FHD", "HD", "1920x1080", "unknown"]
        case "ext": options = ["png", "jpg", "svg", "wav", "mp3", "mov", "mp4", "drt"]
        case "size": options = [">10MB", "<1MB"]
        default: return []
        }
        return options.filter { $0.lowercased().hasPrefix(value) && $0.lowercased() != value }.map {
            SearchCompletion(label: head + $0, expression: prefix + head + $0 + " ")
        }
    }
}
