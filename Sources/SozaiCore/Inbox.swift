import Foundation
import SQLite3

public enum InboxFilter: String, Codable, Sendable {
    // 保存済みの検索・サイドバーと互換性を保つため、保存値は表示名と分ける。
    case latest = "今回の取り込み"
    // 旧版で並べ替え・非表示にしたサイドバーと保存済み検索を読み込むためだけに残す。
    case retired = "登録待ち"

    public func matches(_ item: Asset) -> Bool {
        self == .latest && item.library == .materials && item.arrival?.latest == true
    }
}

public struct Arrival: Hashable, Sendable {
    let folder: Int64
    let batch: String
    public let latest: Bool
    public let notify: Bool
}

extension Catalog {
    // 素材の正常な走査と同じトランザクションで基準を更新する。
    // 作品の逆引きで先に台帳に載った素材も、ここで初めて見つけたら新着。
    func trackIntake(root: String, ids: Set<Int64>) throws -> Set<Int64> {
        let known = try db.query("SELECT id FROM inbox_roots WHERE path=?", [root]) { sqlite3_column_int64($0, 0) }
        let folder: Int64
        if let id = known.first {
            folder = id
        } else {
            let new = try db.query("INSERT INTO inbox_roots(path) VALUES(?) RETURNING id", [root]) {
                sqlite3_column_int64($0, 0)
            }
            guard let id = new.first else { throw CatalogError.invalidRow }
            folder = id
        }
        let key = String(folder)
        let previous = try db.query("SELECT asset FROM inbox WHERE folder=?", [key]) { sqlite3_column_int64($0, 0) }
        let arrivals = ids.subtracting(previous)
        guard !arrivals.isEmpty else { return [] }
        let batch = known.isEmpty ? "" : UUID().uuidString
        for id in arrivals {
            try Task.checkCancellation()
            // 旧台帳の NOT NULL 列には固定値を入れ、既存の値も判定には使わない。
            _ = try db.query("INSERT INTO inbox(folder,asset,batch,pending) VALUES(?,?,?,0)",
                             [key, String(id), batch]) { _ in () }
        }
        if !batch.isEmpty {
            _ = try db.query("UPDATE inbox_roots SET latest=?, notify=1 WHERE id=?", [batch, key]) { _ in () }
        }
        return arrivals
    }

    func withIntake(_ items: [Asset], folders: LibraryFolders) throws -> [Asset] {
        let rows = try db.query("""
            SELECT asset, folder, batch, batch=latest, notify, path
            FROM inbox JOIN inbox_roots ON inbox_roots.id=folder
            WHERE batch!=''
            """) { row in
            let latest = sqlite3_column_int(row, 3) != 0
            let entry = Arrival(folder: sqlite3_column_int64(row, 1), batch: String(cString: sqlite3_column_text(row, 2)),
                                latest: latest, notify: latest && sqlite3_column_int(row, 4) != 0)
            return (String(cString: sqlite3_column_text(row, 5)), sqlite3_column_int64(row, 0), entry)
        }
        var index = [String: [Int64: Arrival]]()
        for (root, id, entry) in rows { index[root, default: [:]][id] = entry }
        return items.map { asset in
            var item = asset
            if let location = folders.location(of: item.file.path), location.root == .materials {
                item.materialFolder = location.path
                item.arrival = index[location.path]?[item.id]
            }
            return item
        }
    }

    public func deferIntake(for items: [Asset]) throws {
        for entry in Set(items.compactMap(\.arrival)) where entry.notify {
            try deferIntake(entry)
        }
    }

    public func deferIntake(_ arrival: Arrival) throws {
        _ = try db.query("UPDATE inbox_roots SET notify=0 WHERE id=? AND latest=?",
                         [String(arrival.folder), arrival.batch]) { _ in () }
    }
}
