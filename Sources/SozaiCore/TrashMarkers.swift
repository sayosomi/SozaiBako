import Foundation
import SQLite3

/// 移動前に確定した原本と、実際に移動できた原本を台帳を残したまま保護する。
/// 直前の移動バッチは TrashLastBatch で管理する。
private struct TrashMarkerKey: Hashable {
    let asset: Int64
    let role: TrashRole
    let path: String
    let operation: String?
}

struct TrashMarker: Sendable {
    let asset: Int64
    let library: Library
    let role: TrashRole
    let original: TrashFileIdentity
    let operation: String?

    var file: URL { original.file }
    fileprivate var key: TrashMarkerKey { TrashMarkerKey(asset: asset, role: role, path: file.path, operation: operation) }
    var companion: CompanionRole? { CompanionRole(rawValue: role.rawValue.lowercased()) }
}

extension Catalog {
    func trashMarkers(at path: String? = nil) throws -> [TrashMarker] {
        let wherePath = path == nil ? "" : " WHERE t.path=?"
        let sql = "SELECT t.asset,t.role,t.path,t.receipt,NULL,a.area FROM trash_markers t LEFT JOIN assets a ON a.id=t.asset" + wherePath
            + " UNION ALL SELECT t.asset,t.role,t.path,t.original,t.operation,a.area FROM trash_intents t LEFT JOIN assets a ON a.id=t.asset" + wherePath
        return try db.query(sql, path.map { [$0, $0] } ?? []) { row in
            guard let rawRole = sqlite3_column_text(row, 1), let role = TrashRole(rawValue: String(cString: rawRole)),
                  let rawPath = sqlite3_column_text(row, 2), let rawRecord = sqlite3_column_text(row, 3),
                  let rawArea = sqlite3_column_text(row, 5), let library = Library(rawValue: String(cString: rawArea))
            else { throw CatalogError.invalidRow }
            let data = Data(String(cString: rawRecord).utf8)
            let operation = sqlite3_column_text(row, 4).map { String(cString: $0) }
            let original = try operation == nil ? JSONDecoder().decode(TrashReceipt.self, from: data).original
                : JSONDecoder().decode(TrashFileIdentity.self, from: data)
            guard original.file.path == String(cString: rawPath) else { throw CatalogError.invalidRow }
            return TrashMarker(asset: sqlite3_column_int64(row, 0), library: library, role: role, original: original, operation: operation)
        }
    }

    /// ファイル操作の前にすべての対象の同一性を永続化する。別接続・再起動からも保護する。
    func recordTrashIntent(_ plan: TrashPlan, operation: String) throws -> Int {
        let identities = Dictionary(uniqueKeysWithValues: plan.identities.map { ($0.file.path, $0) })
        var seen = Set<TrashMarkerKey>()
        for group in plan.groups {
            let id = group.target.markerAsset
            for entry in group.entries {
                guard seen.insert(TrashMarkerKey(asset: id, role: entry.role, path: entry.file.path, operation: operation)).inserted else { continue }
                guard let original = identities[entry.file.path], let uuid = original.volumeUUID, !uuid.isEmpty
                else { throw CatalogError.invalidRow }
                let json = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
                _ = try db.query("INSERT INTO trash_intents(asset,role,path,original,operation) VALUES(?,?,?,?,?)",
                                 [String(id), entry.role.rawValue, original.file.path, json, operation]) { _ in () }
            }
        }
        return seen.count
    }

    /// 移動を実際に確認したものだけ記録し、台帳の本体・履歴・関連の行は消さない。
    func recordTrash(_ receipt: TrashReceipt, groups: [TrashGroup], operation: String) throws {
        let json = String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
        for group in groups {
            let id = group.target.markerAsset
            for entry in group.entries where entry.file.path == receipt.original.file.path {
                _ = try db.query("""
                    INSERT INTO trash_markers(asset,role,path,receipt) VALUES(?,?,?,?)
                    ON CONFLICT(asset,role,path) DO UPDATE SET receipt=excluded.receipt
                    """, [String(id), entry.role.rawValue, receipt.original.file.path, json]) { _ in () }
                _ = try db.query("DELETE FROM trash_intents WHERE asset=? AND role=? AND path=? AND operation=?",
                                 [String(id), entry.role.rawValue, receipt.original.file.path, operation]) { _ in () }
            }
        }
    }

    func trashIdentityAllows(_ file: URL) throws -> Bool {
        let marks = try trashMarkers(at: URL(fileURLWithPath: file.path).path)
        guard !marks.isEmpty else { return true }
        guard let actual = try? TrashFileIdentity.read(file) else { return false }
        return marks.allSatisfy { $0.original.matchesRestoredOriginal(actual) }
    }

    /// Finder で同じ原本を戻した際、濁点の表記だけが変わることがある。
    /// 親と原本を確認済みの本体だけ、登録前に SQLite のキーを現在の表記にそろえる。
    func reconcileRestoredPath(_ path: String) throws {
        let file = URL(fileURLWithPath: path)
        let marks = try trashMarkers(at: file.path)
        guard !marks.isEmpty else { return }
        guard let actual = try? TrashFileIdentity.read(file),
              marks.allSatisfy({ $0.original.matchesRestoredOriginal(actual) }) else { throw CatalogError.invalidFile }
        for mark in marks where mark.role == .body {
            let old = try db.query("SELECT path FROM assets WHERE id=?", [String(mark.asset)]) {
                String(cString: sqlite3_column_text($0, 0))
            }.first
            guard let old, old == path else { throw CatalogError.invalidFile }
            guard !old.utf8.elementsEqual(path.utf8) else { continue }
            // 旧台帳に合成形・分解形が共存する場合、復元した ID がディスクの表記を使う。
            // 既存の行を置換せず、同じ場所の表記だけを一つのトランザクションで入れ替える。
            try db.execute("SAVEPOINT restored_spelling")
            do {
                let temporary = UUID().uuidString
                let displaced = try db.query("UPDATE assets SET path=? WHERE path=? AND area=? RETURNING id",
                                             [temporary, path, mark.library.rawValue]) { sqlite3_column_int64($0, 0) }
                let updated = try db.query("UPDATE assets SET path=? WHERE id=? AND path=? RETURNING id",
                                           [path, String(mark.asset), old]) { sqlite3_column_int64($0, 0) }
                guard updated == [mark.asset] else { throw CatalogError.invalidFile }
                if let other = displaced.first {
                    let saved = try db.query("UPDATE assets SET path=? WHERE id=? AND path=? RETURNING id",
                                             [old, String(other), temporary]) { sqlite3_column_int64($0, 0) }
                    guard saved == [other] else { throw CatalogError.invalidFile }
                }
                try db.execute("RELEASE restored_spelling")
            } catch {
                try db.execute("ROLLBACK TO restored_spelling; RELEASE restored_spelling")
                throw error
            }
        }
    }

    /// 正常走査中、同じ場所へ同一の原本が戻ったものだけ復元済みにする。
    /// 新しい同名ファイルには、以前の原本の ID や付属判断を誤って与えない。
    func reconcileTrash(_ inventory: Inventory, edit: CompanionEdit?) throws ->
        (files: [URL], companions: [URL], conflicts: [URL], waiting: [Int64: [CompanionRole: URL]], restored: [TrashMarker]) {
        var marks = try trashMarkers()
        let found = Set((inventory.files + inventory.companionFiles).map(\.path))
        var restored = [TrashMarker]()
        var conflicts = [String: URL]()
        for mark in marks where found.contains(mark.file.path) {
            if let actual = try? TrashFileIdentity.read(mark.file), mark.original.matchesRestoredOriginal(actual) {
                restored.append(mark)
            } else {
                conflicts[mark.file.path] = mark.file
            }
        }
        let keys = Set(restored.map(\.key))
        marks.removeAll { keys.contains($0.key) }
        if let edit {
            // 付属の対応を明示的に変更した場合だけ、元の役割の復元待ちを解除する。
            let role = TrashRole(edit.role)
            guard !marks.contains(where: { $0.asset == edit.id && $0.role == role && $0.operation != nil })
            else { throw CompanionError.unavailable }
            _ = try db.query("DELETE FROM trash_markers WHERE asset=? AND role=?", [String(edit.id), role.rawValue]) { _ in () }
            marks.removeAll { $0.asset == edit.id && $0.role == role && $0.operation == nil }
        }
        var waiting: [Int64: [CompanionRole: URL]] = [:]
        for mark in marks {
            if mark.library != .works, let role = mark.companion { waiting[mark.asset, default: [:]][role] = mark.file }
        }
        let excluded = Set(marks.map { $0.file.path })
        return (inventory.files.filter { !excluded.contains($0.path) },
                inventory.companionFiles.filter { !excluded.contains($0.path) },
                conflicts.values.filter { excluded.contains($0.path) }.sorted { $0.path < $1.path }, waiting, restored)
    }

    /// 登録・関連更新まで同じ原本であることを再確認する。移動の印はこの確認まで残す。
    func finishTrashReconciliation(_ restored: [TrashMarker]) throws {
        var reconciled = Set<String>()
        for marker in restored {
            guard let actual = try? TrashFileIdentity.read(marker.file),
                  marker.original.matchesRestoredOriginal(actual) else { throw CocoaError(.fileReadUnknown) }
            reconciled.insert(marker.file.path)
            if let operation = marker.operation {
                _ = try db.query("DELETE FROM trash_intents WHERE asset=? AND role=? AND path=? AND operation=?",
                                 [String(marker.asset), marker.role.rawValue, marker.file.path, operation]) { _ in () }
            } else {
                _ = try db.query("DELETE FROM trash_markers WHERE asset=? AND role=? AND path=?",
                                 [String(marker.asset), marker.role.rawValue, marker.file.path]) { _ in () }
            }
        }
        if !reconciled.isEmpty, let batch = try lastTrashRestoreBatch() {
            let remaining = batch.entries.filter { entry in
                let file = entry.receipt.original.file
                guard reconciled.contains(file.path), let actual = try? TrashFileIdentity.read(file) else { return true }
                return !entry.receipt.original.matchesRestoredOriginal(actual)
            }
            if remaining != batch.entries { try storeLastTrashBatch(TrashRestoreBatch(operation: batch.operation, entries: remaining)) }
        }
    }

}

extension TrashTarget {
    var markerAsset: Int64 {
        switch self {
        case .asset(_, let id), .version(_, let id), .work(let id), .candidate(let id): id
        }
    }
}

extension Catalog {
    func pairAwaitingTrashRestore(_ version: WorkVersion) throws -> Bool {
        if try !trashMarkers(at: version.video.path).isEmpty { return true }
        if let drt = version.drt { return try !trashMarkers(at: drt.path).isEmpty }
        return false
    }

    // 作品共通・管理外の明示登録は走査一覧に現れない。登録された正確な原本だけを照合する。
    func reconcileWorkTrashOutsideInventory(state: FolderState, folders: LibraryFolders) throws -> [URL] {
        try db.execute("BEGIN IMMEDIATE")
        defer { try? db.execute("ROLLBACK") }
        var restored: [TrashMarker] = [], conflicts = Set<URL>()
        for marker in try trashMarkers() where marker.library == .works {
            guard folders.owner(of: marker.file.path) == nil || state == .ready else { continue }
            if let actual = try? TrashFileIdentity.read(marker.file), marker.original.matchesRestoredOriginal(actual) {
                restored.append(marker)
            } else if !TrashFileIdentity.missing(marker.file) {
                conflicts.insert(marker.file)
            }
        }
        try finishTrashReconciliation(restored)
        try db.execute("COMMIT")
        return conflicts.sorted { $0.path < $1.path }
    }
}
