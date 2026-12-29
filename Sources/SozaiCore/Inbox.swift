import Foundation
import SQLite3

public enum InboxFilter: String, Codable, CaseIterable, Sendable {
    case latest = "今回の取り込み", pending = "登録待ち"

    public func matches(_ item: Asset) -> Bool {
        guard item.library == .materials, let entry = item.arrival else { return false }
        return self == .pending ? entry.pending : entry.latest
    }
}

public struct Arrival: Equatable, Sendable {
    let folder: Int64
    let batch: String
    public let latest: Bool
    public let pending: Bool
    public let notify: Bool
}

extension Catalog {
    // 素材の正常な走査と同じトランザクションで基準を更新する。
    // 作品の逆引きで先に台帳に載った素材も、ここで初めて見つけたら新着。
    func trackIntake(root: String, ids: Set<Int64>) throws {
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
        guard !arrivals.isEmpty else { return }
        let batch = known.isEmpty ? "" : UUID().uuidString
        for id in arrivals {
            try Task.checkCancellation()
            _ = try db.query("INSERT INTO inbox(folder,asset,batch,pending) VALUES(?,?,?,?)",
                             [key, String(id), batch, batch.isEmpty ? "0" : "1"]) { _ in () }
        }
        if !batch.isEmpty {
            _ = try db.query("UPDATE inbox_roots SET latest=?, notify=1 WHERE id=?", [batch, key]) { _ in () }
        }
    }

    func withIntake(_ items: [Asset], root: String) throws -> [Asset] {
        let rows = try db.query("""
            SELECT asset, folder, batch, batch=latest, pending, notify
            FROM inbox JOIN inbox_roots ON inbox_roots.id=folder
            WHERE path=? AND batch!='' AND (pending OR batch=latest)
            """, [root]) { row in
            let latest = sqlite3_column_int(row, 3) != 0
            let pending = sqlite3_column_int(row, 4) != 0
            let entry = Arrival(folder: sqlite3_column_int64(row, 1), batch: String(cString: sqlite3_column_text(row, 2)),
                                latest: latest, pending: pending,
                                notify: latest && pending && sqlite3_column_int(row, 5) != 0)
            return (sqlite3_column_int64(row, 0), entry)
        }
        guard !rows.isEmpty else { return items }
        let index = Dictionary(uniqueKeysWithValues: rows)
        return items.map { asset in
            var item = asset
            item.arrival = index[item.id]
            return item
        }
    }

    public func deferIntake(_ arrival: Arrival) throws {
        _ = try db.query("UPDATE inbox_roots SET notify=0 WHERE id=? AND latest=?",
                         [String(arrival.folder), arrival.batch]) { _ in () }
    }
}
