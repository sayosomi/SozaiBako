import Foundation
import SQLite3

extension Asset {
    public var tagList: [String] {
        TagText.stored(tags)
    }
}

public struct TagChoices: Sendable {
    public let counts: [String: Int]
    public let frequent: [String]
    private let all: [String]

    public init(_ assets: [Asset], among library: [Asset]) {
        let kinds = Set(assets.map(\.media))
        var frequencies = [String: Int]()
        var names = Set<String>()
        for item in library where !item.tags.isEmpty {
            for tag in item.tagList {
                names.insert(tag)
                if kinds.contains(item.media) { frequencies[tag, default: 0] += 1 }
            }
        }
        all = names.sorted()
        frequent = frequencies.keys.sorted {
            let a = frequencies[$0]!, b = frequencies[$1]!
            return a == b ? $0 < $1 : a > b
        }
        var found = [String: Int]()
        for item in assets {
            for tag in Set(item.tagList) { found[tag, default: 0] += 1 }
        }
        counts = found
    }

    public func canonical(_ name: String) -> String {
        all.contains(name) ? name : all.first { TagText.equivalent($0, name) } ?? name
    }

    public func suggestions(_ query: String, recent: [String]) -> (recent: [String], more: [String]) {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let first = Array(recent.filter { counts[$0] == nil && frequent.contains($0) }.prefix(4))
            return (first, Array(frequent.lazy.filter { counts[$0] == nil && !first.contains($0) }.prefix(8)))
        }
        guard let tags = TagText.input(query), tags.count == 1, let q = tags.first else { return ([], []) }
        func same(_ value: String) -> Bool {
            TagText.equivalent(value, q)
        }
        let exact = canonical(q)
        let rest = all.lazy.filter { counts[$0] == nil && !same($0) && $0.localizedCaseInsensitiveContains(q) }
        return ([], (counts[exact] == nil ? [exact] : []) + rest.prefix(11))
    }
}

public struct TagEdit: Sendable {
    public private(set) var adding = [String]()
    public private(set) var removing = Set<String>()
    public init() {}

    public var additionsOnly: Self {
        var result = Self()
        result.adding = adding
        return result
    }

    public func isAdding(_ tag: String) -> Bool {
        TagText.contains(adding, equivalentTo: tag)
    }

    public mutating func toggle(_ tag: String, remove: Bool = false) {
        if remove {
            adding.removeAll { $0 == tag }
            if !removing.insert(tag).inserted { removing.remove(tag) }
        } else {
            removing.remove(tag)
            if let i = adding.firstIndex(where: { TagText.equivalent($0, tag) }) { adding.remove(at: i) }
            else { adding.append(tag) }
        }
    }

    /// テキストの確定では繰り返し入力しても追加を取り消さない。
    public mutating func addTags(_ tags: [String]) {
        for tag in tags {
            removing.remove(tag)
            if !isAdding(tag) { adding.append(tag) }
        }
    }

    public func changes(_ assets: [Asset]) -> [AssetChange] {
        assets.compactMap { item in
            let old = item.tagList
            let retained = old.filter { !removing.contains($0) }
            // 旧台帳の複数表記は消さず、新たな同値タグだけを追加しない。
            let next = retained + adding.filter { !TagText.contains(retained, equivalentTo: $0) }
            guard old != next else { return nil }
            return AssetChange(item, [.tags: TagText.storage(next)])
        }
    }
}

extension Catalog {
    public func recentTags(for assets: [Asset]) throws -> [String] {
        let kinds = Set(assets.map { $0.media.rawValue })
        var seen = Set<String>()
        let entries = try db.query("SELECT kind, tag FROM tag_history ORDER BY rowid DESC") {
            (String(cString: sqlite3_column_text($0, 0)), String(cString: sqlite3_column_text($0, 1)))
        }
        return entries.compactMap { kind, tag in
            kinds.contains(kind) && seen.insert(tag).inserted ? tag : nil
        }
    }

    func rememberTags(_ tags: [String], kind: MediaType) throws {
        for tag in tags {
            _ = try db.query("INSERT OR REPLACE INTO tag_history(kind,tag) VALUES (?,?)", [kind.rawValue, tag]) { _ in () }
        }
        _ = try db.query("""
            DELETE FROM tag_history WHERE kind=? AND rowid NOT IN
            (SELECT rowid FROM tag_history WHERE kind=? ORDER BY rowid DESC LIMIT 80)
            """, [kind.rawValue, kind.rawValue]) { _ in () }
    }

    @discardableResult
    public func applyTags(_ edit: TagEdit, to assets: [Asset], materialGroupClaims: MaterialGroupClaims? = nil) throws -> EditReceipt? {
        let changes = edit.changes(assets)
        guard !changes.isEmpty else { return nil }
        return try applyInfo(changes, materialGroupClaims: materialGroupClaims)
    }
}
