import Foundation
import SQLite3

public enum ReviewState: String, Codable, Sendable {
    case unknown = "未確認", checked = "確認済み", outdated = "再確認が必要"
}

public enum LicenseRole: String, CaseIterable, Codable, Sendable {
    case material = "素材", software = "音声ソフト", speaker = "話者", artist = "絵の作者", character = "キャラクター"
}

public enum Permission: String, CaseIterable, Codable, Sendable {
    case unknown = "未確認", allowed = "可", limited = "条件付き", prohibited = "不可"
}

public enum Obligation: String, CaseIterable, Codable, Sendable {
    case unknown = "未確認", required = "必要", limited = "条件付き", optional = "任意・不要"
}

public struct LicenseClause: Equatable, Codable, Sendable {
    public var role: LicenseRole = .material
    public var name = ""
    public var url = ""
    public var evidence = ""
    public var terms = ""
    public var commercial: Permission = .unknown
    public var editing: Permission = .unknown
    public var credit: Obligation = .unknown
    public var wording = ""
    public var parent: Obligation = .unknown
    public var workID = ""
    public init() {}

    public var complete: Bool {
        ![url, evidence, terms].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            && commercial != .unknown && editing != .unknown && credit != .unknown && parent != .unknown
            && (![commercial, editing].contains(.limited) && ![credit, parent].contains(.limited)
                || !terms.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
}

public struct LicenseRecord: Equatable, Codable, Sendable {
    public var clauses = [LicenseClause()]
    public var date = ""
    public private(set) var state = ReviewState.unknown
    public private(set) var revision = UUID()
    public init() {}

    mutating func prepare(previous: Self?, confirming: Bool) throws {
        guard !clauses.isEmpty else { throw LicenseError.incomplete }
        for i in clauses.indices {
            clauses[i].url = try AssetField.source.normalized(clauses[i].url)
        }
        date = try AssetField.acquired.normalized(date)
        let changed = clauses != previous?.clauses || date != previous?.date
        if confirming {
            guard !date.isEmpty, clauses.allSatisfy(\.complete) else { throw LicenseError.incomplete }
            state = .checked
        } else {
            state = previous?.state ?? .unknown
            if state == .checked && changed { state = .outdated }
        }
        if !changed, state == previous?.state, let previous { revision = previous.revision }
        else { revision = UUID() }
    }
}

public enum LicenseError: Error { case incomplete, invalidSet, duplicateSet, missing }

public enum LicenseKey: Hashable, Sendable {
    case asset(Int64), group(String), supplement(String)
    var raw: String {
        switch self {
        case .asset(let id): "asset-" + String(id)
        case .group(let name): "group-" + name
        case .supplement(let id): "entry-" + id
        }
    }
}

public struct LicenseBook: Sendable {
    var records = [String: LicenseRecord]()
    public internal(set) var memberships = [Int64: String]()
    public var groups: [String] { records.keys.filter { $0.hasPrefix("group-") }.map { String($0.dropFirst(6)) }.sorted() }
    public func record(_ key: LicenseKey) -> LicenseRecord? { records[key.raw] }
    public func effective(_ key: LicenseKey) -> LicenseRecord? {
        if let direct = record(key) { return direct }
        guard case .asset(let id) = key, let name = memberships[id] else { return nil }
        return record(.group(name))
    }
}

extension Catalog {
    public func licenses() throws -> LicenseBook {
        var book = LicenseBook()
        let records = try db.query("SELECT key,info FROM licenses") { row in
            let json = String(cString: sqlite3_column_text(row, 1))
            return (String(cString: sqlite3_column_text(row, 0)),
                    try JSONDecoder().decode(LicenseRecord.self, from: Data(json.utf8)))
        }
        book.records = Dictionary(uniqueKeysWithValues: records)
        let links = try db.query("SELECT id,name FROM license_sets") { row in
            (sqlite3_column_int64(row, 0), String(cString: sqlite3_column_text(row, 1)))
        }
        book.memberships = Dictionary(uniqueKeysWithValues: links)
        return book
    }

    public func saveLicense(_ input: LicenseRecord, for key: LicenseKey, confirming: Bool,
                            newMembers: [Int64]? = nil) throws {
        var record = input
        let previous = try licenses().record(key)
        if case .group(let name) = key {
            guard !name.isEmpty, name == name.trimmingCharacters(in: .whitespacesAndNewlines),
                  !name.contains("\0") else { throw LicenseError.invalidSet }
            if newMembers != nil, previous != nil { throw LicenseError.duplicateSet }
        } else if newMembers != nil { throw LicenseError.invalidSet }
        try record.prepare(previous: previous, confirming: confirming)
        let value = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        try db.execute("BEGIN IMMEDIATE")
        do {
            _ = try db.query("INSERT OR REPLACE INTO licenses(key,info) VALUES(?,?)", [key.raw, value]) { _ in () }
            if let newMembers, case .group(let name) = key { try linkSet(newMembers, name: name) }
            try db.execute("COMMIT")
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }

    public func assignSet(_ ids: [Int64], name: String?) throws {
        if let name, try licenses().record(.group(name)) == nil { throw LicenseError.invalidSet }
        try db.execute("BEGIN IMMEDIATE")
        do {
            try linkSet(ids, name: name)
            try db.execute("COMMIT")
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }

    private func linkSet(_ ids: [Int64], name: String?) throws {
        for id in ids {
            if let name {
                let rows = try db.query("""
                    INSERT OR REPLACE INTO license_sets(id,name)
                    SELECT id,? FROM assets WHERE id=? AND area!='works' RETURNING id
                    """, [name, String(id)]) { sqlite3_column_int64($0, 0) }
                guard rows.first == id else { throw LicenseError.missing }
            } else {
                _ = try db.query("DELETE FROM license_sets WHERE id=?", [String(id)]) { _ in () }
            }
        }
    }

    public func useGroupLicense(_ id: Int64) throws {
        guard try licenses().memberships[id] != nil else { throw LicenseError.invalidSet }
        _ = try db.query("DELETE FROM licenses WHERE key=?", [LicenseKey.asset(id).raw]) { _ in () }
    }
}
