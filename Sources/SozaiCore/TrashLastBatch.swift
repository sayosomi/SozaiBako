import Foundation
import SQLite3

/// 直前のアプリ操作で実際の移動先まで確認できた原本のみ。現在の台帳上の関連から再構成しない。
public struct TrashRestoreEntry: Codable, Equatable, Sendable {
    public let receipt: TrashReceipt
    public let libraries: [Library]
}

public struct TrashRestoreBatch: Codable, Equatable, Sendable {
    let operation: String
    public let entries: [TrashRestoreEntry]
}

extension Catalog {
    func lastTrashAttempt() throws -> String? {
        try db.query("SELECT operation FROM trash_last_attempt WHERE singleton=1") {
            String(cString: sqlite3_column_text($0, 0))
        }.first
    }

    func setLastTrashAttempt(_ operation: String?) throws {
        if let operation {
            _ = try db.query("INSERT OR REPLACE INTO trash_last_attempt(singleton,operation) VALUES(1,?)", [operation]) { _ in () }
        } else {
            try db.execute("DELETE FROM trash_last_attempt WHERE singleton=1")
        }
    }

    /// 途中終了で移動結果が不明なとき、古い別操作の復元を誤って提供しない。
    public func lastTrashRestoreBatch() throws -> TrashRestoreBatch? {
        guard try lastTrashAttempt() == nil else { return nil }
        return try db.query("SELECT operation,batch FROM trash_last_batch WHERE singleton=1") { row in
            guard let operation = sqlite3_column_text(row, 0), let bytes = sqlite3_column_text(row, 1) else {
                throw CatalogError.invalidRow
            }
            let batch = try JSONDecoder().decode(TrashRestoreBatch.self, from: Data(String(cString: bytes).utf8))
            guard batch.operation == String(cString: operation), !batch.entries.isEmpty else { throw CatalogError.invalidRow }
            return batch
        }.first
    }

    func storeLastTrashBatch(_ batch: TrashRestoreBatch) throws {
        if batch.entries.isEmpty {
            try db.execute("DELETE FROM trash_last_batch WHERE singleton=1")
        } else {
            let json = String(decoding: try JSONEncoder().encode(batch), as: UTF8.self)
            _ = try db.query("INSERT OR REPLACE INTO trash_last_batch(singleton,operation,batch) VALUES(1,?,?)",
                             [batch.operation, json]) { _ in () }
        }
    }

    /// 移動結果の確定時のみ直前バッチを置き換える。全件失敗なら前のバッチと不明状態をそのまま残す。
    func finalizeLastTrash(_ operation: String, previousAttempt: String?, entries: [TrashRestoreEntry]) throws {
        guard try lastTrashAttempt() == operation else { throw CatalogError.invalidRow }
        if !entries.isEmpty {
            try storeLastTrashBatch(TrashRestoreBatch(operation: operation, entries: entries))
            try setLastTrashAttempt(nil)
        } else {
            try setLastTrashAttempt(previousAttempt)
        }
    }

    func recoverLastTrashFinalization(_ operation: String, previousAttempt: String?, entries: [TrashRestoreEntry]) throws {
        // RAISE(ROLLBACK) 等で操作中の書き込み全体が失敗しても、前段の確定済みガードは残る。
        try? db.execute("ROLLBACK")
        try db.execute("BEGIN IMMEDIATE")
        defer { try? db.execute("ROLLBACK") }
        try finalizeLastTrash(operation, previousAttempt: previousAttempt, entries: entries)
        try db.execute("COMMIT")
    }
}

extension TrashPlan {
    func restoreEntries(from results: [TrashFileResult]) -> [TrashRestoreEntry] {
        results.compactMap { result in
            guard case .moved(let receipt) = result.status else { return nil }
            let owners = groups.filter { $0.entries.contains(where: { $0.file.path == result.file.path }) }
            let libraries = Set(owners.map { group -> Library in
                if case .asset(let area, _) = group.target { return area }
                return .works
            })
            return TrashRestoreEntry(receipt: receipt, libraries: Library.allCases.filter(libraries.contains))
        }
    }
}
