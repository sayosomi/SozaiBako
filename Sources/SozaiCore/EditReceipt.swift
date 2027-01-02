import Foundation
import SQLite3

/// プレビューを作成した時点の値を条件にして更新する。
public struct AssetChange: Sendable {
    public let asset: Asset
    public let fields: [AssetField: String]

    init(_ asset: Asset, _ fields: [AssetField: String]) {
        self.asset = asset
        self.fields = fields
    }
}

public struct EditReceipt: Sendable {
    let changes: [AssetChange]
    var registration: RegistrationReceipt? = nil
    var posting: [PostingReceipt] = []
    var materialGroups: [MaterialGroupEdit] = []
    var filenameTagPlan: FilenameTagPreview? = nil
    public var isFilenameTagEdit: Bool { filenameTagPlan != nil }
    public var changesMaterialGroups: Bool { !materialGroups.isEmpty }
    public var count: Int { registration?.items.count ?? Set(changes.map { $0.asset.id } + posting.map(\.asset) + materialGroups.flatMap { ($0.before?.members ?? []) + ($0.after?.members ?? []) }).count }

    /// 自動追加・移動は取り消せない。新しい履歴から順に戻した場合の所属で、復元できる操作だけを残す。
    public static func invalidatedByGrouping(_ history: [Self], groups: [MaterialGroup],
                                             move: MaterialGroupFolderPlan? = nil) -> IndexSet {
        var records = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, $0) })
        if let move { records[move.group.id] = move.group }
        var owners = [Int64: UUID]()
        for group in records.values {
            for member in group.members { owners[member] = group.id }
        }
        let moved = Set(move?.sources ?? [])
        var invalid = IndexSet()
        var fields = [Int64: Set<AssetField>]()
        var postings = Set<Int64>()
        var sets = Set<String>()
        for index in history.indices.reversed() {
            let receipt = history[index]
            if !moved.isEmpty && (receipt.registration?.items.contains { moved.contains($0.file) } == true
                || receipt.filenameTagPlan?.entries.contains { moved.contains($0.file) } == true
                || receipt.changes.contains { fields[$0.asset.id]?.isDisjoint(with: $0.fields.keys) == false }
                || receipt.posting.contains { postings.contains($0.asset) }
                || receipt.registration.map { $0.created && $0.group.map(sets.contains) == true } == true) {
                // 一括操作は分割できない。残る変更と同じ項目を前提にした古い操作も除く。
                invalid.insert(index)
                for change in receipt.changes { fields[change.asset.id, default: []].formUnion(change.fields.keys) }
                postings.formUnion(receipt.posting.map(\.asset))
                if let group = receipt.registration?.group { sets.insert(group) }
                continue
            }
            for edit in receipt.materialGroups {
                guard let id = edit.before?.id ?? edit.after?.id, id != move?.group.id, records[id] == edit.after,
                      edit.before?.members.contains(where: { owners[$0] != nil && owners[$0] != id }) != true else {
                    invalid.insert(index)
                    continue
                }
                for member in edit.after?.members ?? [] { owners[member] = nil }
                for member in edit.before?.members ?? [] { owners[member] = id }
                records[id] = edit.before
            }
        }
        return invalid
    }
}

extension Catalog {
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

    func writeChanges(_ changes: [AssetChange], reversing: Bool = false) throws {
        var byKind = [MediaType: [String]]()
        for change in changes {
            try Task.checkCancellation()
            let item = change.asset
            let keys = AssetField.allCases.filter { change.fields[$0] != nil }
            guard !keys.isEmpty else { continue }
            let columns = keys.map { $0.rawValue + "=?" }
            let after = try keys.map { try $0.normalized(change.fields[$0]!) }
            let before = keys.map { $0.value(in: item) }
            let (values, expected) = reversing ? (before, after) : (after, before)
            let sql = "UPDATE assets SET " + columns.joined(separator: ", ") +
                " WHERE id=? AND area=? AND " + columns.joined(separator: " AND ") + " RETURNING id"
            let rows = try db.query(sql, values + [String(item.id), item.library.rawValue] + expected) {
                sqlite3_column_int64($0, 0)
            }
            guard rows.first == item.id else { throw CatalogError.unknownRecord }
            guard item.library == .materials else { continue }
            if keys.contains(.source) || keys.contains(.author) {
                _ = try db.query("INSERT OR REPLACE INTO source_history(asset) VALUES (?)", [String(item.id)]) { _ in () }
            }
            if !reversing, let index = keys.firstIndex(of: .tags) {
                let old = Set(item.tagList)
                for tag in TagText.stored(after[index]) where !tag.isEmpty && !old.contains(tag) {
                    if byKind[item.media]?.contains(tag) != true { byKind[item.media, default: []].append(tag) }
                }
            }
        }
        for (kind, names) in byKind { try rememberTags(names, kind: kind) }
    }

    public func undoEdit(_ receipt: EditReceipt) throws {
        try atomicEdit {
            if let registration = receipt.registration { try undoRegistration(registration) }
            if let plan = receipt.filenameTagPlan { try validateFilenameTagUndo(plan) }
            try writeChanges(receipt.changes, reversing: true)
            try undoPosting(receipt.posting)
            try undoMaterialGroups(receipt.materialGroups)
        }
    }
}
