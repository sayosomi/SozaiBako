import Foundation
import SQLite3

public enum CompanionRole: String, Codable, CaseIterable, Sendable {
    case txt, lab

    public var label: String { rawValue.uppercased() }
}

public enum CompanionChoice: Codable, Equatable, Sendable {
    case automatic
    case excluded
    case selected(URL)
}

public struct CompanionRelation: Codable, Equatable, Sendable {
    public let role: CompanionRole
    public let choice: CompanionChoice
    public let candidates: [URL]
    public let file: URL?
    public let needsReview: Bool
}

public enum CompanionError: Error {
    case unavailable, invalidSelection, alreadyAssigned
}

private struct CompanionKey: Hashable {
    let folder: String
    let stem: String

    init(_ file: URL) {
        folder = file.deletingLastPathComponent().path
        stem = file.deletingPathExtension().lastPathComponent
    }
}

/// Resolve roles independently after the complete inventory is known.
enum AudioCompanions {
    static func resolve<ID: Hashable>(bodies: [ID: URL], files: [URL],
                        choices: [ID: [CompanionRole: CompanionChoice]]) -> [ID: [CompanionRelation]] {
        let grouped = Dictionary(grouping: files, by: CompanionKey.init)
        var result: [ID: [CompanionRelation]] = [:]
        for role in CompanionRole.allCases {
            let candidates = bodies.mapValues { body in
                (grouped[CompanionKey(body)] ?? []).filter {
                    $0.pathExtension.lowercased() == role.rawValue
                }.sorted { $0.path < $1.path }
            }
            var claims: [URL: Set<ID>] = [:]
            var explicit: [URL: Set<ID>] = [:]
            for (id, options) in candidates {
                switch choices[id]?[role] ?? .automatic {
                case .excluded: break
                case .automatic:
                    for option in options { claims[option, default: []].insert(id) }
                case .selected(let file):
                    if options.contains(file) {
                        claims[file, default: []].insert(id)
                        explicit[file, default: []].insert(id)
                    }
                }
            }
            for (id, options) in candidates {
                let choice = choices[id]?[role] ?? .automatic
                var file: URL?
                var review = false
                switch choice {
                case .excluded: break
                case .automatic:
                    if options.count == 1, let only = options.first, claims[only] == [id] {
                        file = only
                    } else { review = !options.isEmpty }
                case .selected(let selected):
                    if options.contains(selected), explicit[selected] == [id] {
                        file = selected
                    } else { review = true }
                }
                result[id, default: []].append(CompanionRelation(
                    role: role, choice: choice, candidates: options, file: file, needsReview: review))
            }
        }
        return result
    }
}

struct CompanionEdit {
    let id: Int64
    let role: CompanionRole
    let choice: CompanionChoice
}

extension Catalog {
    private func companionRecords() throws -> [Int64: [CompanionRelation]] {
        let rows = try db.query("SELECT asset, relations FROM audio_companions") { row in
            guard let bytes = sqlite3_column_text(row, 1) else { throw CatalogError.invalidRow }
            let relations = try JSONDecoder().decode([CompanionRelation].self, from: Data(String(cString: bytes).utf8))
            return (sqlite3_column_int64(row, 0), relations)
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    func withCompanions(_ items: [Asset]) throws -> [Asset] {
        let records = try companionRecords()
        return items.map { asset in
            var item = asset
            item.companions = records[item.id] ?? []
            return item
        }
    }

    // Called only within the successful material inventory transaction.
    func updateCompanions(bodies: [Int64: URL], files: [URL], edit: CompanionEdit?) throws {
        let records = try companionRecords()
        var choices = records.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.role, $0.choice) }) }
        if let edit {
            guard bodies[edit.id] != nil else { throw CompanionError.invalidSelection }
            if case .selected(let selected) = edit.choice {
                guard let body = bodies[edit.id], CompanionKey(body) == CompanionKey(selected),
                      selected.pathExtension.lowercased() == edit.role.rawValue,
                      files.contains(selected) else { throw CompanionError.invalidSelection }
                guard !bodies.keys.contains(where: {
                    $0 != edit.id && choices[$0]?[edit.role] == .selected(selected)
                }) else { throw CompanionError.alreadyAssigned }
            }
            choices[edit.id, default: [:]][edit.role] = edit.choice
        }
        let updated = AudioCompanions.resolve(bodies: bodies, files: files, choices: choices)
        for (id, relations) in updated where records[id] != relations {
            let json = String(decoding: try JSONEncoder().encode(relations), as: UTF8.self)
            _ = try db.query("""
                INSERT INTO audio_companions(asset,relations) VALUES(?,?)
                ON CONFLICT(asset) DO UPDATE SET relations=excluded.relations
                """, [String(id), json]) { _ in () }
        }
    }

    /// コピーの直前に現在の同名候補を、通常走査と同じ判定と保存済みの判断で照合する。
    /// 未登録の WAV も候補を共有し得るので含める。台帳は変更しない。
    func currentCompanion(for shown: Asset, role: CompanionRole) throws -> URL? {
        guard shown.library == .materials, shown.file.pathExtension.lowercased() == "wav" else { return nil }
        let scope = try folders()
        let inventory = Inventory.readSiblings(of: shown.file, folders: scope)
        guard inventory.state == .ready else { return nil }
        let key = CompanionKey(shown.file)
        let bodies = Dictionary(uniqueKeysWithValues: inventory.files.filter {
            $0.pathExtension.lowercased() == "wav" && CompanionKey($0) == key
        }.map { ($0.path, $0) })
        guard bodies[shown.file.path] != nil else { return nil }
        var choices: [String: [CompanionRole: CompanionChoice]] = [:]
        for file in bodies.values {
            let result = try db.query("""
                SELECT assets.id, assets.area, audio_companions.relations
                FROM assets LEFT JOIN audio_companions ON audio_companions.asset=assets.id
                WHERE assets.path=?
                """, [file.path]) { row -> (Int64, String, [CompanionRelation]) in
                guard let area = sqlite3_column_text(row, 1) else { throw CatalogError.invalidRow }
                let records = try sqlite3_column_text(row, 2).map {
                    try JSONDecoder().decode([CompanionRelation].self, from: Data(String(cString: $0).utf8))
                } ?? []
                return (sqlite3_column_int64(row, 0), String(cString: area), records)
            }.first
            if file.path == shown.file.path {
                guard let result, result.0 == shown.id, result.1 == Library.materials.rawValue else { return nil }
            }
            if let result {
                choices[file.path] = Dictionary(uniqueKeysWithValues: result.2.map { ($0.role, $0.choice) })
            }
        }
        let matches = AudioCompanions.resolve(bodies: bodies, files: inventory.companionFiles, choices: choices)
        return matches[shown.file.path]?.first { $0.role == role }?.file
    }

    /// Re-read the same inventory before accepting a choice, never edit the originals.
    public func setCompanion(id: Int64, role: CompanionRole, choice: CompanionChoice) throws -> ScanResult {
        try addingAppearances(inventory(.materials, companionEdit: CompanionEdit(id: id, role: role, choice: choice)))
    }
}
