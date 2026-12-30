import Foundation
import SQLite3

public struct SourcePair: Hashable, Sendable {
    public let url: String
    public let author: String
}

public enum InfoAssist {
    public static func day(_ offset: Int, from date: Date = Date()) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = calendar
        format.timeZone = calendar.timeZone
        format.dateFormat = "yyyy-MM-dd"
        return format.string(from: calendar.date(byAdding: .day, value: offset, to: date) ?? date)
    }

    public static func append(_ text: String, to note: String) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty { return note }
        return note + (note.isEmpty || note.hasSuffix("\n") ? "" : "\n") + line
    }

    /// 補完時は URL と作者を一組として扱い、片方でも入力済みなら両方を保持する。
    public static func changes(_ assets: [Asset], fields: [AssetField: String], filling: Bool) -> [AssetChange] {
        assets.compactMap { item in
            var next = fields
            if filling {
                next = [:]
                let url = fields[.source] ?? "", author = fields[.author] ?? ""
                if item.source.isEmpty && item.author.isEmpty &&
                    !(url + author).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    next[.source] = url
                    next[.author] = author
                }
                if item.acquired.isEmpty, let day = fields[.acquired], !day.isEmpty {
                    next[.acquired] = day
                }
                if let text = fields[.note] {
                    let note = append(text, to: item.note)
                    if note != item.note { next[.note] = note }
                }
            } else if next[.author] != nil || next[.source] != nil {
                // 片方だけ指定した場合も、もう片方が更新されていないかを保存直前に確かめる。
                next[.source] = next[.source] ?? item.source
                next[.author] = next[.author] ?? item.author
            }
            guard next.contains(where: { $0.key.value(in: item) != $0.value }) else { return nil }
            return AssetChange(item, next)
        }
    }
}

extension Catalog {
    public func recentSources(in assets: [Asset]) throws -> [SourcePair] {
        let ids = try db.query("SELECT asset FROM source_history ORDER BY rowid DESC") { sqlite3_column_int64($0, 0) }
        var available = [Int64: SourcePair]()
        for item in assets where item.library == .materials && !item.source.isEmpty {
            available[item.id] = SourcePair(url: item.source, author: item.author)
        }
        var recent = [SourcePair]()
        for id in ids + assets.reversed().map(\.id) {
            guard let value = available[id], !recent.contains(value) else { continue }
            recent.append(value)
            if recent.count == 8 { break }
        }
        return recent
    }

    public func applyInfo(_ changes: [AssetChange], posting: [PostingChange] = [],
                          publication: PublicationCheck? = nil, materialGroupClaims: MaterialGroupClaims? = nil) throws -> EditReceipt? {
        guard !changes.isEmpty || posting.contains(where: { !$0.patch.isEmpty }) else { return nil }
        var receipts = [PostingReceipt]()
        try atomicEdit {
            if let materialGroupClaims { try verifyMaterialGroupClaims(materialGroupClaims) }
            if let publication {
                let ids = Set(changes.map { $0.asset.id } + posting.map { $0.asset.id })
                _ = try postingEditAssets(publication, ids: ids)
            }
            try writeChanges(changes)
            receipts = try writePosting(posting)
        }
        return EditReceipt(changes: changes, posting: receipts)
    }
}
