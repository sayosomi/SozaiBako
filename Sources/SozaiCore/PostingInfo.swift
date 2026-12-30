import Foundation
import SQLite3

/// クレジット要否の記録元を、従来の投稿本文計算用の Bool と分ける。
public enum PostingRequirement: String, Codable, Equatable, Sendable {
    case unregistered, unnecessary, required, legacyUnregistered, legacyUnnecessary, legacyRequired

    public var choice: Bool? {
        switch self {
        case .required, .legacyRequired: true
        case .unnecessary, .legacyUnnecessary: false
        case .unregistered, .legacyUnregistered: nil
        }
    }

    public var label: String {
        switch self {
        case .unregistered: "未登録"
        case .required: "必要"
        case .unnecessary: "不要"
        case .legacyRequired: "必要（旧記録）"
        case .legacyUnnecessary: "不要（旧記録）"
        case .legacyUnregistered: "未登録（旧記録あり）"
        }
    }
}

/// 新しい入力は素材ごとに1 ID・二択・1文面。旧条件の複数の値は明示変更まで個別に保持する。
public struct PostingInfo: Codable, Equatable, Sendable {
    public let ids: [String]
    public let required: Bool
    public let wordings: [String]
    // 旧版では複数の条件ごとに表記の要否を持った。未編集の間はその表記範囲も保持。
    let legacyExportWordings: [String]?
    // 旧投稿履歴はこれらのキーを持たないため、追加情報は任意のまま復号する。
    fileprivate let requirement: PostingRequirement?
    fileprivate let idsLegacy: Bool?
    fileprivate let wordingsLegacy: Bool?

    init(ids: [String], required: Bool, wordings: [String], legacyExportWordings: [String]? = nil,
         requirement: PostingRequirement? = nil, idsLegacy: Bool? = nil, wordingsLegacy: Bool? = nil) {
        self.ids = ids
        self.required = required
        self.wordings = wordings
        self.legacyExportWordings = legacyExportWordings
        self.requirement = requirement
        self.idsLegacy = idsLegacy
        self.wordingsLegacy = wordingsLegacy
    }

    public var creditRequirement: PostingRequirement { requirement ?? (required ? .required : .unnecessary) }
    public var hasLegacyIDs: Bool { ids.count > 1 || idsLegacy == true }
    public var hasLegacyWordings: Bool { wordings.count > 1 || wordingsLegacy == true }

    public var exportWordings: [String] {
        required ? (legacyExportWordings ?? wordings) : []
    }

    public static let empty = Self(ids: [], required: false, wordings: [], requirement: .unregistered)

    static func legacy(_ record: LicenseRecord?) -> Self {
        let clauses = record?.clauses ?? []
        let ids = unique(clauses.flatMap { clause in
            clause.workID.split(whereSeparator: { $0.isWhitespace || [",", "，", "、"].contains($0) }).map(String.init)
        })
        let needed = clauses.filter { $0.credit != .optional }
        let allWords = unique(clauses.map(\.wording).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        let neededWords = unique(needed.map(\.wording).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
        let required = needed.contains { $0.credit == .required || $0.credit == .limited || !$0.wording.isEmpty }
        let origin: PostingRequirement
        if required { origin = .legacyRequired }
        else if record == nil { origin = .unregistered }
        else if !clauses.isEmpty && clauses.allSatisfy({ $0.credit == .optional }) { origin = .legacyUnnecessary }
        else { origin = .legacyUnregistered }
        return Self(ids: ids, required: required, wordings: allWords,
                    legacyExportWordings: allWords == neededWords ? nil : neededWords,
                    requirement: origin, idsLegacy: !ids.isEmpty ? true : nil,
                    wordingsLegacy: !allWords.isEmpty ? true : nil)
    }

    static func unique(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// nil はその項目の変更なし。空文字と false は明示的な変更。
public struct PostingPatch: Codable, Equatable, Sendable {
    public var id: String?
    public var required: Bool?
    public var wording: String?
    public init(id: String? = nil, required: Bool? = nil, wording: String? = nil) {
        self.id = id; self.required = required; self.wording = wording
    }
    public var isEmpty: Bool { id == nil && required == nil && wording == nil }

    func normalized() throws -> Self {
        var result = self
        if let id {
            let value = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.contains(where: { $0.isWhitespace || [",", "，", "、"].contains($0) || $0 == "\u{0}" }) else { throw PostingError.id }
            result.id = value
        }
        if let wording {
            guard !wording.contains("\u{0}") else { throw PostingError.wording }
            result.wording = wording
        }
        return result
    }

    func applying(to base: PostingInfo) -> PostingInfo {
        PostingInfo(ids: id.map { $0.isEmpty ? [] : [$0] } ?? base.ids,
                    required: required ?? base.required,
                    wordings: wording.map { $0.isEmpty ? [] : [$0] } ?? base.wordings,
                    legacyExportWordings: required == nil && wording == nil ? base.legacyExportWordings : nil,
                    requirement: required.map { $0 ? .required : .unnecessary } ?? base.requirement,
                    idsLegacy: id == nil ? base.idsLegacy : nil,
                    wordingsLegacy: wording == nil ? base.wordingsLegacy : nil)
    }

    func overlay(_ patch: Self) -> Self {
        Self(id: patch.id ?? id, required: patch.required ?? required, wording: patch.wording ?? wording)
    }
}

/// 編集画面の集約表示。混在でも空欄と区別し、明示入力の有無をパッチに残す。
public struct PostingDraft: Equatable, Sendable {
    public let items: [PostingInfo]
    public var patch: PostingPatch
    public init(items: [PostingInfo], patch: PostingPatch = PostingPatch()) {
        self.items = items
        self.patch = patch
    }
    public var idMixed: Bool { mixed(items.map(\.ids)) }
    public var wordingMixed: Bool { mixed(items.map(\.wordings)) }
    public var commonRequired: Bool? {
        guard let first = items.first?.creditRequirement.choice,
              items.allSatisfy({ $0.creditRequirement.choice == first }) else { return nil }
        return first
    }
    public var requirementMixed: Bool {
        guard let first = items.first else { return false }
        return items.contains { $0.creditRequirement.choice != first.creditRequirement.choice }
    }
    public var requiredChoice: Bool? { patch.required ?? commonRequired }
    /// 同じ選択に戻したときは変更を残さない。旧条件の文面範囲を暗黙に変更しない。
    public mutating func chooseRequired(_ required: Bool) {
        patch.required = required == commonRequired ? nil : required
    }
    public var showWording: Bool { patch.required ?? items.contains(where: \.required) }
    public var idText: String { patch.id ?? (idMixed ? "" : items.first?.ids.first ?? "") }
    public var wordingText: String { patch.wording ?? (wordingMixed ? "" : items.first?.wordings.first ?? "") }
    private func mixed(_ values: [[String]]) -> Bool {
        values.first.map { first in first.count > 1 || values.contains { $0 != first } } ?? false
    }
}

public enum PostingError: Error { case id, wording }

public struct PostingChange: Sendable {
    public let asset: Asset
    public let patch: PostingPatch
    public init(asset: Asset, patch: PostingPatch) { self.asset = asset; self.patch = patch }
}

struct PostingReceipt: Sendable {
    let asset: Int64
    let library: Library
    let before: PostingPatch
    let after: PostingPatch
}

extension Catalog {
    func postingOverrides() throws -> [Int64: PostingPatch] {
        let rows = try db.query("SELECT asset,info FROM posting_metadata") { row in
            let json = String(cString: sqlite3_column_text(row, 1))
            return (sqlite3_column_int64(row, 0), try JSONDecoder().decode(PostingPatch.self, from: Data(json.utf8)))
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    func postingInfo(_ asset: Int64, book: LicenseBook, overrides: [Int64: PostingPatch]) -> PostingInfo {
        (overrides[asset] ?? PostingPatch()).applying(to: .legacy(book.effective(.asset(asset))))
    }

    private func storePosting(_ patch: PostingPatch, asset: Int64, library: Library) throws {
        if patch.isEmpty {
            let rows = try db.query("SELECT id FROM assets WHERE id=? AND area=?",
                                    [String(asset), library.rawValue]) { sqlite3_column_int64($0, 0) }
            guard rows.first == asset else { throw CatalogError.unknownRecord }
            _ = try db.query("DELETE FROM posting_metadata WHERE asset=?", [String(asset)]) { _ in () }
        } else {
            let value = String(decoding: try JSONEncoder().encode(patch), as: UTF8.self)
            let rows = try db.query("""
                INSERT INTO posting_metadata(asset,info) SELECT id,? FROM assets WHERE id=? AND area=?
                ON CONFLICT(asset) DO UPDATE SET info=excluded.info RETURNING asset
                """, [value, String(asset), library.rawValue]) { sqlite3_column_int64($0, 0) }
            guard rows.first == asset else { throw CatalogError.unknownRecord }
        }
    }

    func writePosting(_ changes: [PostingChange]) throws -> [PostingReceipt] {
        let book = try licenses(), overrides = try postingOverrides()
        var receipts = [PostingReceipt](), seen = Set<Int64>()
        for change in changes where !change.patch.isEmpty {
            try Task.checkCancellation()
            let asset = change.asset
            let patch = try change.patch.normalized()
            guard asset.library != .works, seen.insert(asset.id).inserted else { throw CatalogError.unknownRecord }
            let current = postingInfo(asset.id, book: book, overrides: overrides)
            guard (patch.id == nil || current.ids == asset.posting.ids),
                  (patch.required == nil || (current.required == asset.posting.required &&
                                              current.creditRequirement == asset.posting.creditRequirement)),
                  (patch.wording == nil || current.wordings == asset.posting.wordings) else { throw CatalogError.unknownRecord }
            let before = overrides[asset.id] ?? PostingPatch()
            let after = before.overlay(patch)
            guard before != after else { continue }
            try storePosting(after, asset: asset.id, library: asset.library)
            receipts.append(PostingReceipt(asset: asset.id, library: asset.library, before: before, after: after))
        }
        return receipts
    }

    func undoPosting(_ receipts: [PostingReceipt]) throws {
        let overrides = try postingOverrides()
        for receipt in receipts {
            guard overrides[receipt.asset] == receipt.after else { throw CatalogError.unknownRecord }
            try storePosting(receipt.before, asset: receipt.asset, library: receipt.library)
        }
    }
}
