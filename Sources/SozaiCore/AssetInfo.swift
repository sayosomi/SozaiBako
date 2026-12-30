import Foundation

public enum AssetField: String, CaseIterable, Sendable {
    case title, tags, author, source, acquired, note

    public func value(in asset: Asset) -> String {
        switch self {
        case .title: asset.title
        case .tags: asset.tags
        case .author: asset.author
        case .source: asset.source
        case .acquired: asset.acquired
        case .note: asset.note
        }
    }

    // 公開ページの ID・見出しは残し、明らかな認証・署名パラメータがあれば登録しない。
    private static func privateParameters(_ text: String?) -> Bool {
        guard let text else { return false }
        return text.lowercased().components(separatedBy: CharacterSet(charactersIn: "&;?")).contains {
            let name = $0.prefix(while: { $0 != "=" }).filter(\.isLetter)
            return ["token", "signature", "password", "apikey", "credential", "secret", "expires"]
                .contains(where: { name.contains($0) }) ||
                ["sig", "key", "auth", "authorization", "passwd", "pwd", "session", "sessionid"].contains(String(name))
        }
    }

    func normalized(_ input: String) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        switch self {
        case .note: return input
        case .tags:
            return TagText.storage(TagText.stored(text))
        case .source:
            guard let url = URLComponents(string: text), ["https", "http"].contains(url.scheme?.lowercased()),
                  url.host?.isEmpty == false, url.password == nil, url.user == nil,
                  !text.contains(where: \.isWhitespace),
                  !Self.privateParameters(url.query), !Self.privateParameters(url.fragment)
            else { throw InfoError.source }
        case .acquired:
            let format = DateFormatter()
            format.locale = Locale(identifier: "en_US_POSIX")
            format.calendar = Calendar(identifier: .gregorian)
            format.timeZone = TimeZone(secondsFromGMT: 0)
            format.dateFormat = "yyyy-MM-dd"
            guard let date = format.date(from: text), format.string(from: date) == text
            else { throw InfoError.date }
        default: break
        }
        return text
    }
}

public enum InfoError: Error { case source, date }

/// 複数選択では変更を指定した項目だけを送る。空文字による消去と変更なしを区別する。
public struct InfoDraft: Sendable {
    public let ids: [Int64]
    public let mixed: Set<AssetField>
    public var fields: [AssetField: String]
    public var enabled = Set<AssetField>()
    private let initial: [AssetField: String]

    public init(_ assets: [Asset]) {
        ids = assets.map(\.id)
        var shared = [AssetField: String]()
        var varied = Set<AssetField>()
        for key in AssetField.allCases {
            guard let first = assets.first else { break }
            let value = key.value(in: first)
            if assets.allSatisfy({ key.value(in: $0) == value }) {
                shared[key] = key == .tags ? TagText.display(first.tagList) : value
            }
            else { varied.insert(key) }
        }
        initial = shared
        mixed = varied
        fields = shared
    }

    public var invalidTags: Bool {
        (ids.count == 1 || enabled.contains(.tags)) && TagText.input(fields[.tags] ?? "") == nil
    }

    public var changes: [AssetField: String] {
        var values = [AssetField: String]()
        for key in AssetField.allCases {
            let text = fields[key] ?? ""
            if ids.count > 1 ? enabled.contains(key) : initial[key] != text {
                if key == .tags {
                    if let tags = TagText.input(text) { values[key] = TagText.storage(tags) }
                } else { values[key] = text }
            }
        }
        return values
    }
}
