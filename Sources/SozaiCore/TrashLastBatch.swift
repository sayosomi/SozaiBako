import Darwin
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
    /// 同じ操作で先に確定した受領証だけは中断後も利用できる（実行は専用 lock で直列化）。
    public func lastTrashRestoreBatch() throws -> TrashRestoreBatch? {
        let attempt = try lastTrashAttempt()
        let batch = try db.query("SELECT operation,batch FROM trash_last_batch WHERE singleton=1") { row in
            guard let operation = sqlite3_column_text(row, 0), let bytes = sqlite3_column_text(row, 1) else {
                throw CatalogError.invalidRow
            }
            let batch = try JSONDecoder().decode(TrashRestoreBatch.self, from: Data(String(cString: bytes).utf8))
            guard batch.operation == String(cString: operation), !batch.entries.isEmpty else { throw CatalogError.invalidRow }
            return batch
        }.first
        guard attempt == nil || batch?.operation == attempt else { return nil }
        return batch
    }

    // SQLite の別 fd を開閉すると POSIX の DB lock に干渉するため、台帳を所有する
    // 実際のディレクトリ inode に flock する。置換可能な別 lock ファイルは作らない。
    func acquireTrashOperationLease() -> Int32? {
        let fd = open(locations.support.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        guard trashLedgerMatches(fd: fd), flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        guard trashLedgerMatches(fd: fd) else {
            releaseTrashOperationLease(fd)
            return nil
        }
        return fd
    }

    /// flock は open-file description に紐付く。別スレッドで fork した子が exec 前に
    /// O_CLOEXEC の fd を一時的に継承している場合、親の close だけでは lock が残り得る。
    /// 自身が保持する lock を操作終了時に明示的に解除してから fd を閉じる。
    func releaseTrashOperationLease(_ fd: Int32) {
        while flock(fd, LOCK_UN) != 0 && errno == EINTR {}
        close(fd)
    }

    func trashLedgerMatches(fd: Int32) -> Bool {
        guard let trashLedgerParent, let trashLedgerFile else { return false }
        var opened = stat(), directory = stat(), file = stat()
        return fstat(fd, &opened) == 0 && TrashObjectIdentity(opened) == trashLedgerParent
            && stat(locations.support.path, &directory) == 0 && TrashObjectIdentity(directory) == trashLedgerParent
            && lstat(locations.support.appending(path: "Library.sqlite").path, &file) == 0
            && TrashObjectIdentity(file) == trashLedgerFile
    }

    func trashLedgerDataVersion() throws -> Int64 {
        guard let version = try db.query("PRAGMA data_version", row: { sqlite3_column_int64($0, 0) }).first
        else { throw CatalogError.invalidRow }
        return version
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
    func finalizeLastTrash(_ operation: String, previousAttempt: String?, entries: [TrashRestoreEntry],
                           published: Bool = false) throws {
        guard try lastTrashAttempt() == operation else { throw CatalogError.invalidRow }
        if !entries.isEmpty {
            // 途中まで既に確定していた場合、他の走査で手動復元済みになった受領証を再登録しない。
            if !published { try storeLastTrashBatch(TrashRestoreBatch(operation: operation, entries: entries)) }
            try setLastTrashAttempt(nil)
        } else {
            try setLastTrashAttempt(previousAttempt)
        }
    }

    func recoverLastTrashFinalization(_ operation: String, previousAttempt: String?, entries: [TrashRestoreEntry],
                                      published: Bool = false) throws {
        // RAISE(ROLLBACK) 等で操作中の書き込み全体が失敗しても、前段の確定済みガードは残る。
        try? db.execute("ROLLBACK")
        try db.execute("BEGIN IMMEDIATE")
        defer { try? db.execute("ROLLBACK") }
        try finalizeLastTrash(operation, previousAttempt: previousAttempt, entries: entries, published: published)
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
