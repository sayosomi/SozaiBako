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
    public func changesGroup(_ id: UUID) -> Bool {
        materialGroups.contains { $0.before?.id == id || $0.after?.id == id }
    }
    public var count: Int { registration?.items.count ?? Set(changes.map { $0.asset.id } + posting.map(\.asset) + materialGroups.flatMap { ($0.before?.members ?? []) + ($0.after?.members ?? []) }).count }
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
