import Foundation
import SQLite3

public enum CompanionRole: String, Codable, CaseIterable, Sendable {
    case txt, lab, xml, drt

    public var label: String { rawValue.uppercased() }

    public func available(in library: Library) -> Bool {
        switch self {
        case .txt, .lab: library == .materials
        case .xml: library == .footage
        case .drt: library == .works
        }
    }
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
    /// ゴミ箱移動を確認した付属がまだ元の場所に戻っていない。
    public let awaitingRestore: URL?

    init(role: CompanionRole, choice: CompanionChoice, candidates: [URL], file: URL?,
         needsReview: Bool, awaitingRestore: URL? = nil) {
        self.role = role
        self.choice = choice
        self.candidates = candidates
        self.file = file
        self.needsReview = needsReview
        self.awaitingRestore = awaitingRestore
    }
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

    init(folder: String, stem: String) {
        self.folder = folder
        self.stem = stem
    }
}

/// 本体と付属の種類、および同じ階層の候補名だけを管理区分ごとに変える。
enum CompanionPolicy: Equatable {
    case audio, footage

    init?(library: Library) {
        switch library {
        case .materials: self = .audio
        case .footage: self = .footage
        case .works: return nil
        }
    }

    var roles: [CompanionRole] { self == .audio ? [.txt, .lab] : [.xml] }
    func acceptsBody(_ file: URL) -> Bool {
        file.pathExtension.lowercased() == (self == .audio ? "wav" : "mp4")
    }

    func acceptsCompanion(_ file: URL) -> Bool {
        roles.contains { $0.rawValue == file.pathExtension.lowercased() }
    }

    private func keys(for body: URL) -> [CompanionKey] {
        let exact = CompanionKey(body)
        if self == .footage {
            return [exact, CompanionKey(folder: exact.folder, stem: exact.stem + "M01")]
        }
        return [exact]
    }

    func matches(_ body: URL, file: URL, role: CompanionRole) -> Bool {
        acceptsBody(body) && roles.contains(role) && file.pathExtension.lowercased() == role.rawValue
            && keys(for: body).contains(CompanionKey(file))
    }

    func canShareCandidates(_ a: URL, _ b: URL) -> Bool {
        acceptsBody(a) && acceptsBody(b) && !Set(keys(for: a)).isDisjoint(with: keys(for: b))
    }

    /// 役割ごとに、全候補が揃ってから自動判定と明示指定を解決する。
    func resolve<ID: Hashable>(bodies: [ID: URL], files: [URL],
                        choices: [ID: [CompanionRole: CompanionChoice]]) -> [ID: [CompanionRelation]] {
        let grouped = Dictionary(grouping: files, by: CompanionKey.init)
        var result: [ID: [CompanionRelation]] = [:]
        for role in roles {
            let candidates = bodies.filter { acceptsBody($0.value) }.mapValues { body in
                keys(for: body).flatMap { grouped[$0] ?? [] }.filter {
                    matches(body, file: $0, role: role)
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

extension CompanionPolicy {
    func currentRelations(for shown: Asset, folders: LibraryFolders,
                          record: (URL) throws -> (Int64, String, [CompanionRelation])?) rethrows -> [CompanionRelation]? {
        let inventory = Inventory.readSiblings(of: shown.file, in: shown.library, folders: folders)
        guard inventory.state == .ready, folders.includes(shown.file) else { return nil }
        let bodies = Dictionary(uniqueKeysWithValues: inventory.files.filter {
            canShareCandidates(shown.file, $0)
        }.map { ($0.path, $0) })
        guard bodies[shown.file.path] != nil else { return nil }
        var choices: [String: [CompanionRole: CompanionChoice]] = [:]
        for file in bodies.values {
            let result = try record(file)
            if file.path == shown.file.path {
                guard let result, result.0 == shown.id, result.1 == shown.library.rawValue else { return nil }
            }
            if let result {
                choices[file.path] = Dictionary(uniqueKeysWithValues: result.2.map { ($0.role, $0.choice) })
            }
        }
        return resolve(bodies: bodies, files: inventory.companionFiles, choices: choices)[shown.file.path]
    }
}

struct CompanionEdit {
    let id: Int64
    let role: CompanionRole
    let choice: CompanionChoice
}

extension Catalog {
    private func companionRecords() throws -> [Int64: [CompanionRelation]] {
        let rows = try db.query("SELECT asset, relations FROM companions") { row in
            guard let bytes = sqlite3_column_text(row, 1) else { throw CatalogError.invalidRow }
            let relations = try JSONDecoder().decode([CompanionRelation].self, from: Data(String(cString: bytes).utf8))
            return (sqlite3_column_int64(row, 0), relations)
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    func withCompanions(_ items: [Asset], policy: CompanionPolicy) throws -> [Asset] {
        let records = try companionRecords()
        return items.map { asset in
            var item = asset
            if policy.acceptsBody(item.file) {
                item.companions = (records[item.id] ?? []).filter { policy.roles.contains($0.role) }
            }
            return item
        }
    }

    // 正常な素材・撮影映像の走査と同一トランザクションで更新する。
    func updateCompanions(policy: CompanionPolicy, bodies: [Int64: URL], files: [URL], edit: CompanionEdit?,
                          waiting: [Int64: [CompanionRole: URL]] = [:]) throws {
        let records = try companionRecords()
        var choices = records.mapValues { Dictionary(uniqueKeysWithValues: $0.map { ($0.role, $0.choice) }) }
        // Finder では本体と付属を別々に戻せる。復元順にかかわらず、同じパスの
        // 濁点表記だけが変わったときは、手動で選んだ付属を現在の URL で照合する。
        let current = Dictionary(grouping: files, by: \.path)
        for id in bodies.keys {
            for role in policy.roles {
                guard case .selected(let selected) = choices[id]?[role],
                      let matches = current[selected.path], matches.count == 1, let match = matches.first,
                      match != selected, let original = selected.absoluteString.removingPercentEncoding,
                      original == match.absoluteString.removingPercentEncoding else { continue }
                choices[id]?[role] = .selected(match)
            }
        }
        if let edit {
            guard bodies[edit.id] != nil, policy.roles.contains(edit.role) else { throw CompanionError.invalidSelection }
            if case .selected(let selected) = edit.choice {
                guard let body = bodies[edit.id], policy.matches(body, file: selected, role: edit.role),
                      files.contains(selected) else { throw CompanionError.invalidSelection }
                guard !bodies.keys.contains(where: {
                    $0 != edit.id && choices[$0]?[edit.role] == .selected(selected)
                }) else { throw CompanionError.alreadyAssigned }
            }
            choices[edit.id, default: [:]][edit.role] = edit.choice
        }
        // 復元待ちの役割を別候補へ自動で結び替えない。明示的な関連編集は通常どおり。
        var resolvingChoices = choices
        for (id, roles) in waiting {
            for role in roles.keys { resolvingChoices[id, default: [:]][role] = .excluded }
        }
        let updated = policy.resolve(bodies: bodies, files: files, choices: resolvingChoices)
        for (id, resolved) in updated {
            let relations = resolved.map { relation in
                guard let expected = waiting[id]?[relation.role] else { return relation }
                return CompanionRelation(role: relation.role, choice: choices[id]?[relation.role] ?? .automatic,
                    candidates: relation.candidates, file: nil, needsReview: true, awaitingRestore: expected)
            }
            guard records[id] != relations else { continue }
            try saveCompanionRecord(relations, id: id)
        }
    }

    func saveCompanionRecord(_ relations: [CompanionRelation], id: Int64) throws {
        let json = String(decoding: try JSONEncoder().encode(relations), as: UTF8.self)
        _ = try db.query("""
            INSERT INTO companions(asset,relations) VALUES(?,?)
            ON CONFLICT(asset) DO UPDATE SET relations=excluded.relations
            """, [String(id), json]) { _ in () }
    }

    // パスに保存した関連判断を、局所的な照合や取り込みの事前検査からも使う。
    func companionRecord(at file: URL) throws -> (Int64, String, [CompanionRelation])? {
        try db.query("""
            SELECT assets.id, assets.area, companions.relations
            FROM assets LEFT JOIN companions ON companions.asset=assets.id
            WHERE assets.path=?
            """, [file.catalogFilePath]) { row -> (Int64, String, [CompanionRelation]) in
            guard let area = sqlite3_column_text(row, 1) else { throw CatalogError.invalidRow }
            let records = try sqlite3_column_text(row, 2).map {
                try JSONDecoder().decode([CompanionRelation].self, from: Data(String(cString: $0).utf8))
            } ?? []
            return (sqlite3_column_int64(row, 0), String(cString: area), records)
        }.first
    }

    /// コピーの直前に現在の同名候補を、通常走査と同じ判定と保存済みの判断で照合する。
    /// 未登録の本体も候補を共有し得るので含める。台帳は変更しない。
    func currentCompanion(for shown: Asset, role: CompanionRole) throws -> URL? {
        guard let policy = CompanionPolicy(library: shown.library),
              policy.acceptsBody(shown.file), policy.roles.contains(role) else { return nil }
        let scope = try folders()
        guard try trashIdentityAllows(shown.file), let file = try policy.currentRelations(for: shown, folders: scope, record: { file in
            try companionRecord(at: file)
        })?.first(where: { $0.role == role })?.file,
              try trashIdentityAllows(file) else { return nil }
        return file
    }

    /// Re-read the same inventory before accepting a choice, never edit the originals.
    public func setCompanion(id: Int64, in library: Library = .materials,
                             role: CompanionRole, choice: CompanionChoice) async throws -> ScanResult {
        guard CompanionPolicy(library: library)?.roles.contains(role) == true else {
            throw CompanionError.invalidSelection
        }
        let snapshot = try inventory(library, companionEdit: CompanionEdit(id: id, role: role, choice: choice))
        let result = try addingAppearances(library == .footage ? try await prepareTakes(snapshot) : snapshot)
        return library == .materials ? try withMaterialGroups(result) : result
    }
}
