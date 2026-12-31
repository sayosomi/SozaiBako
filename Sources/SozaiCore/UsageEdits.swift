import Foundation
import SQLite3

public struct AppearanceInWork: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let work: Int64
    public let title: String
    public let version: String
    public let date: Date
    public let cover: URL?
    public let video: URL
}

public enum UsageFilter: String, CaseIterable, Codable, Sendable {
    case recent = "最近使用"
    case used = "使用済み"
    case unused = "未使用"

    public func matches(_ item: Asset) -> Bool {
        switch self {
        case .recent: item.appearances.contains { $0.date >= Date.now.addingTimeInterval(-30 * 86400) }
        case .used: !item.appearances.isEmpty
        case .unused: item.appearances.isEmpty
        }
    }
}

public struct UseEdit: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let original: String?
    public let replacement: SourceUse?
    public let changed: Date
}

public enum UsageAction: Sendable {
    case use(Int64), named(String), exclude, reset
}

extension UsageHistory {
    /// 自動結果は保持したまま、訂正・除外・合成済み素材の追加を重ねる。
    var resolved: [SourceUse] {
        guard let edits, !edits.isEmpty else { return automatic }
        var output = [SourceUse](), seen = Set<Int64>()
        let counts = Dictionary(automatic.map { ($0.id, $0.count) }, uniquingKeysWith: max)
        for entry in edits.values.sorted(by: { $0.changed > $1.changed }) {
            guard var item = entry.replacement else { continue }
            if let count = counts[item.id] { item.count = count }
            if let key = item.asset, !seen.insert(key).inserted { continue }
            output.append(item)
        }
        for item in automatic where edits[item.id] == nil {
            if let key = item.asset, !seen.insert(key).inserted { continue }
            output.append(item)
        }
        return output
    }
}

extension Catalog {
    func usageEdits() throws -> [Int64: [String: UseEdit]] {
        let rows = try db.query("SELECT version,edits FROM usage_edits") { row in
            let json = String(cString: sqlite3_column_text(row, 1))
            return (sqlite3_column_int64(row, 0), try JSONDecoder().decode([String: UseEdit].self, from: Data(json.utf8)))
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    /// 履歴の当時の分類は書き換えず、同じ台帳IDの現在の設定先を開く。
    public func currentUsageLibrary(asset id: Int64) throws -> Library? {
        let rows = try db.query("SELECT area,path FROM assets WHERE id=? AND id NOT IN (SELECT asset FROM unregistered_materials)", [String(id)]) { row -> (Library, URL) in
            guard let area = sqlite3_column_text(row, 0), let library = Library(rawValue: String(cString: area)),
                  let path = sqlite3_column_text(row, 1) else { throw CatalogError.invalidRow }
            return (library, URL(fileURLWithPath: String(cString: path)))
        }
        let scope = try folders()
        guard let (previous, file) = rows.first, previous != .works, scope.includes(file),
              let source = scope.ownerRoot(of: file.path), source.library != .works,
              source.accepts(MediaType(file)) else { return nil }
        return source.library
    }

    public func editUsage(_ version: Int64, replacing key: String? = nil, action: UsageAction) throws {
        guard let current = try versionsWithUsage().first(where: { $0.id == version }) else { throw CatalogError.unknownRecord }
        let history = current.history
        var edits = history.edits ?? [:]
        let id = key ?? UUID().uuidString
        let item = history.automatic.first { $0.id == id }
        if key != nil, item == nil, edits[id] == nil { throw CatalogError.unknownRecord }
        let count = item?.count ?? 1
        let replacement: SourceUse?
        switch action {
        case .use(let source):
            let files = try assets(in: .materials) + assets(in: .footage)
            guard let file = files.first(where: { $0.id == source }) else { throw CatalogError.unknownRecord }
            if history.used.contains(where: { $0.asset == source && $0.id != key }) && key == nil {
                throw WorkError.duplicate
            }
            replacement = SourceUse(id: id, path: file.file.path, asset: source, library: file.library,
                                    reason: nil, count: count, title: file.rowTitle)
        case .named(let text):
            let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw WorkError.invalidName }
            replacement = SourceUse(id: id, path: nil, asset: nil, library: nil, reason: nil, count: count, supplement: UUID(), title: name)
        case .exclude, .reset:
            guard key != nil else { throw CatalogError.unknownRecord }
            replacement = nil
        }
        if case .reset = action { edits[id] = nil }
        else {
            edits[id] = UseEdit(id: id, original: item?.name ?? edits[id]?.original, replacement: replacement, changed: Date())
        }
        let value = String(decoding: try JSONEncoder().encode(edits), as: UTF8.self)
        _ = try db.query("INSERT OR REPLACE INTO usage_edits(version,edits) VALUES(?,?)",
                         [String(version), value]) { _ in () }
    }

    public func addingAppearances(_ scan: ScanResult) throws -> ScanResult {
        let works = try works()
        let book = try licenses()
        if works.isEmpty && book.records.isEmpty { return scan }
        var index = [Int64: [AppearanceInWork]]()
        for version in try versionsWithUsage() {
            guard let info = works[version.work] else { continue }
            for entry in version.history.used {
                guard let id = entry.asset else { continue }
                let date = version.history.recorded ?? version.history.edits?[entry.id]?.changed ?? .distantPast
                index[id, default: []].append(AppearanceInWork(id: version.id, work: version.work, title: info.name,
                    version: version.name, date: date, cover: info.cover, video: version.video))
            }
        }
        return ScanResult(state: scan.state, items: scan.items.map { item in
            var result = item
            result.reviewState = book.effective(.asset(item.id))?.state ?? .unknown
            result.appearances = (index[item.id] ?? []).sorted { $0.date > $1.date }
            return result
        }, transferContext: scan.transferContext, trashConflicts: scan.trashConflicts,
           materialGroups: scan.materialGroups, rootStates: scan.rootStates,
           materialStates: scan.materialStates)
    }
}
