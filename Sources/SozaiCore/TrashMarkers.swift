import Foundation
import SQLite3

/// 実際に移動できた原本だけを、台帳を残したまま一覧から区別する。
/// アプリ内の復元操作・直前の移動履歴の管理はここでは行わない。
struct TrashMarker: Sendable {
    let asset: Int64
    let role: TrashRole
    let receipt: TrashReceipt

    var file: URL { receipt.original.file }
    var companion: CompanionRole? { CompanionRole(rawValue: role.rawValue.lowercased()) }
}

extension Catalog {
    func trashMarkers(at path: String? = nil) throws -> [TrashMarker] {
        let sql = "SELECT asset,role,path,receipt FROM trash_markers" + (path == nil ? "" : " WHERE path=?")
        return try db.query(sql, path.map { [$0] } ?? []) { row in
            guard let rawRole = sqlite3_column_text(row, 1), let role = TrashRole(rawValue: String(cString: rawRole)),
                  let rawPath = sqlite3_column_text(row, 2), let rawReceipt = sqlite3_column_text(row, 3)
            else { throw CatalogError.invalidRow }
            let receipt = try JSONDecoder().decode(TrashReceipt.self, from: Data(String(cString: rawReceipt).utf8))
            guard receipt.original.file.path == String(cString: rawPath) else { throw CatalogError.invalidRow }
            return TrashMarker(asset: sqlite3_column_int64(row, 0), role: role, receipt: receipt)
        }
    }

    /// 移動を実際に確認したものだけ記録し、台帳の本体・履歴・関連の行は消さない。
    func recordTrash(_ receipt: TrashReceipt, groups: [TrashGroup]) throws {
        let json = String(decoding: try JSONEncoder().encode(receipt), as: UTF8.self)
        for group in groups {
            guard case .asset(let area, let id) = group.target, area == .materials || area == .footage else { continue }
            for entry in group.entries where entry.file.path == receipt.original.file.path {
                _ = try db.query("""
                    INSERT INTO trash_markers(asset,role,path,receipt) VALUES(?,?,?,?)
                    ON CONFLICT(asset,role) DO UPDATE SET path=excluded.path,receipt=excluded.receipt
                    """, [String(id), entry.role.rawValue, receipt.original.file.path, json]) { _ in () }
            }
        }
    }

    func trashIdentityAllows(_ file: URL) throws -> Bool {
        let marks = try trashMarkers(at: file.path)
        guard !marks.isEmpty else { return true }
        guard let actual = try? TrashFileIdentity.read(file) else { return false }
        return marks.allSatisfy { $0.receipt.original.sameOriginal(as: actual) }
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
            if let actual = try? TrashFileIdentity.read(mark.file), mark.receipt.original.sameOriginal(as: actual) {
                restored.append(mark)
            } else {
                conflicts[mark.file.path] = mark.file
            }
        }
        let keys = Set(restored.map { "\($0.asset)/\($0.role.rawValue)" })
        marks.removeAll { keys.contains("\($0.asset)/\($0.role.rawValue)") }
        if let edit {
            // 付属の対応を明示的に変更した場合だけ、元の役割の復元待ちを解除する。
            let role = TrashRole(edit.role)
            _ = try db.query("DELETE FROM trash_markers WHERE asset=? AND role=?", [String(edit.id), role.rawValue]) { _ in () }
            marks.removeAll { $0.asset == edit.id && $0.role == role }
        }
        var waiting: [Int64: [CompanionRole: URL]] = [:]
        for mark in marks {
            if let role = mark.companion { waiting[mark.asset, default: [:]][role] = mark.file }
        }
        let excluded = Set(marks.map { $0.file.path })
        return (inventory.files.filter { !excluded.contains($0.path) },
                inventory.companionFiles.filter { !excluded.contains($0.path) },
                conflicts.values.filter { excluded.contains($0.path) }.sorted { $0.path < $1.path }, waiting, restored)
    }

    /// 登録・関連更新まで同じ原本であることを再確認する。移動の印はこの確認まで残す。
    func finishTrashReconciliation(_ restored: [TrashMarker]) throws {
        for marker in restored {
            guard let actual = try? TrashFileIdentity.read(marker.file),
                  marker.receipt.original.sameOriginal(as: actual) else { throw CocoaError(.fileReadUnknown) }
            _ = try db.query("DELETE FROM trash_markers WHERE asset=? AND role=?",
                             [String(marker.asset), marker.role.rawValue]) { _ in () }
        }
    }

}
