import Foundation
import SQLite3

extension Asset {
    public var tagList: [String] {
        tags.components(separatedBy: CharacterSet(charactersIn: ",，、\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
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

    public func suggestions(_ query: String, recent: [String]) -> (recent: [String], more: [String]) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty {
            let first = Array(recent.filter { counts[$0] == nil && frequent.contains($0) }.prefix(4))
            return (first, Array(frequent.lazy.filter { counts[$0] == nil && !first.contains($0) }.prefix(8)))
        }
        guard !q.contains(where: { ",，、\n".contains($0) }) else { return ([], []) }
        func same(_ value: String) -> Bool {
            value.compare(q, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }
        let exact = all.first(where: same) ?? q
        let rest = all.lazy.filter { counts[$0] == nil && !same($0) && $0.localizedCaseInsensitiveContains(q) }
        return ([], (counts[exact] == nil ? [exact] : []) + rest.prefix(11))
    }
}

public struct TagEdit: Sendable {
    public private(set) var adding = [String]()
    public private(set) var removing = Set<String>()
    public init() {}

    public mutating func toggle(_ tag: String, remove: Bool = false) {
        if remove {
            adding.removeAll { $0 == tag }
            if !removing.insert(tag).inserted { removing.remove(tag) }
        } else {
            removing.remove(tag)
            if let i = adding.firstIndex(of: tag) { adding.remove(at: i) }
            else { adding.append(tag) }
        }
    }

    public func changes(_ assets: [Asset]) -> [AssetChange] {
        assets.compactMap { item in
            let old = item.tagList
            let next = old.filter { !removing.contains($0) } + adding.filter { !old.contains($0) }
            guard old != next else { return nil }
            return AssetChange(item, [.tags: next.joined(separator: ", ")])
        }
    }
}

/// プレビューを作成した時点の値を条件にして更新する。
public struct AssetChange: Sendable {
    public let asset: Asset
    public let fields: [AssetField: String]

    init(_ asset: Asset, _ fields: [AssetField: String]) {
        self.asset = asset
        self.fields = fields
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

    func atomicEdit(_ operation: () throws -> Void) throws {
        try db.execute("BEGIN IMMEDIATE")
        do {
            try operation()
            try Task.checkCancellation()
            try db.execute("COMMIT")
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }

    func writeChanges(_ changes: [AssetChange]) throws {
        for change in changes {
            try Task.checkCancellation()
            let item = change.asset
            let keys = AssetField.allCases.filter { change.fields[$0] != nil }
            guard !keys.isEmpty else { continue }
            let columns = keys.map { $0.rawValue + "=?" }
            let values = try keys.map { try $0.normalized(change.fields[$0]!) }
            let expected = keys.map { $0.value(in: item) }
            let sql = "UPDATE assets SET " + columns.joined(separator: ", ") +
                " WHERE id=? AND area=? AND " + columns.joined(separator: " AND ") + " RETURNING id"
            let rows = try db.query(sql, values + [String(item.id), item.library.rawValue] + expected) {
                sqlite3_column_int64($0, 0)
            }
            guard rows.first == item.id else { throw CatalogError.unknownRecord }
        }
    }

    public func applyTags(_ edit: TagEdit, to assets: [Asset]) throws {
        let changes = edit.changes(assets)
        guard !changes.isEmpty else { return }
        try atomicEdit {
            try writeChanges(changes)
            for (kind, items) in Dictionary(grouping: changes, by: { $0.asset.media }) {
                let added = edit.adding.filter { tag in items.contains { !$0.asset.tagList.contains(tag) } }
                try rememberTags(added, kind: kind)
            }
        }
    }
}
