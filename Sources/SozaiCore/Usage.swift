import Foundation
import SQLite3

public struct SourceUse: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let path: String?
    public let asset: Int64?
    public let library: Library?
    public let reason: String?
    public internal(set) var count: Int
    public internal(set) var supplement: UUID?
    public internal(set) var title: String?
    public var name: String { title ?? path.map { ($0 as NSString).lastPathComponent } ?? id }
}

public struct UsageHistory: Codable, Equatable, Sendable {
    var pair: ExportPair?
    var poolChecked: Bool?
    var automatic = [SourceUse]()
    public internal(set) var warning: String?
    public internal(set) var recorded: Date?

    public internal(set) var edits: [String: UseEdit]?
    public var used: [SourceUse] { resolved.filter { $0.reason == nil } }
    public var pending: [SourceUse] { resolved.filter { $0.reason != nil } }
    public var summary: String {
        if warning != nil { return "履歴を要確認" }
        if recorded == nil && used.isEmpty { return "履歴未登録" }
        return "使用 \(used.count) 件" + (pending.isEmpty ? "" : " · 要確認 \(pending.count) 件")
    }
}

extension Catalog {
    func usageReports() throws -> [Int64: UsageHistory] {
        let rows = try db.query("SELECT version,report FROM usage_reports") { row in
            let json = String(cString: sqlite3_column_text(row, 1))
            let history = try JSONDecoder().decode(UsageHistory.self, from: Data(json.utf8))
            return (sqlite3_column_int64(row, 0), history)
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    private func storeHistory(_ history: UsageHistory, for id: Int64) throws {
        let text = String(decoding: try JSONEncoder().encode(history), as: UTF8.self)
        _ = try db.query("INSERT OR REPLACE INTO usage_reports(version,report) VALUES(?,?)",
                         [String(id), text]) { _ in () }
    }

    /// 書き出しの組を確定した時点のファイルだけを使う。前の成功分を失敗結果で置き換えない。
    public func refreshUsage() async throws {
        let old = try usageReports()
        let scope = try folders()
        for version in try rawVersions() {
            try Task.checkCancellation()
            let previous = old[version.id] ?? UsageHistory()
            var history = previous
            if try pairAwaitingTrashRestore(version) {
                // 書き出し監視は移動前の確定済み記録を優先する。元の履歴は書き換えない。
                if history.recorded != nil || !history.automatic.isEmpty {
                    history.warning = "原本が復元待ちです。前の履歴を表示しています。"
                    if previous != history { try storeHistory(history, for: version.id) }
                }
                continue
            }
            guard let drt = version.drt else {
                history.warning = history.pair == nil ? nil : "DRT の関連を解除済みです。前の履歴を表示しています。"
                if previous != history { try storeHistory(history, for: version.id) }
                continue
            }
            let record = try exportRecord(version.id)
            guard let record, !record.isEmpty,
                  let pair = try? JSONDecoder().decode(ExportPair.self, from: Data(record.utf8)),
                  pair.timeline.path == drt.path, pair.video.path == version.video.path, pair.unchanged() else {
                history.warning = "ファイルが未接続か、書き出しの組が未確定です。"
                if previous != history { try storeHistory(history, for: version.id) }
                continue
            }
            let sameFiles = history.pair?.video == pair.video && history.pair?.timeline == pair.timeline
            if sameFiles && history.poolChecked == true && history.warning == nil && !history.automatic.contains(where: { $0.asset == nil && $0.path != nil }) {
                continue
            }
            let reading: TimelineReading
            do {
                let info = try await VideoInfo.read(version.video)
                reading = try TimelineReader.read(drt, scope: .outputFrames(info.frames))
            } catch {
                try Task.checkCancellation()
                guard try exportRecord(version.id) == record, try !pairAwaitingTrashRestore(version) else { continue }
                history.warning = "動画または DRT を読み取れません。前の履歴は保持されます。"
                if previous != history { try storeHistory(history, for: version.id) }
                continue
            }
            try Task.checkCancellation()
            guard try exportRecord(version.id) == record, try folders() == scope, pair.unchanged() else { continue }
            try db.execute("BEGIN IMMEDIATE")
            do {
                guard try !pairAwaitingTrashRestore(version) else {
                    try db.execute("ROLLBACK")
                    continue
                }
                let retained = sameFiles ? history.automatic.filter { $0.asset != nil } : []
                let matched = try match(reading, scope: scope, retaining: retained)
                history.poolChecked = true
                history.warning = nil
                if !sameFiles || matched != history.automatic {
                    history.pair = pair
                    history.automatic = matched
                    history.recorded = pair.video.modified
                }
                if history != previous { try storeHistory(history, for: version.id) }
                try Task.checkCancellation()
                try db.execute("COMMIT")
            } catch {
                try db.execute("ROLLBACK")
                throw error
            }
        }
    }

    private func match(_ reading: TimelineReading, scope: LibraryFolders, retaining: [SourceUse]) throws -> [SourceUse] {
        let saved = Dictionary(uniqueKeysWithValues: retaining.map { ($0.id, $0) })
        var found = [String: SourceUse]()
        // DRT 一版の全クリップで一つのルール版・評価量を共有する。
        // 超過時は呼び出し元の履歴＋登録トランザクションが全件を戻す。
        var tagOperation = AutomaticTagOperation(context: try automaticTagContext(scope))
        for (index, clip) in reading.clips.enumerated() {
            try Task.checkCancellation()
            let original = clip.path
            var area: Library?
            var id: Int64?
            if let path = original, path.hasPrefix("/"), let source = scope.ownerRoot(of: path), source.library != .works {
                let file = URL(fileURLWithPath: path, isDirectory: false)
                if let values = try? file.resourceValues(forKeys: [.canonicalPathKey, .isSymbolicLinkKey, .isRegularFileKey]),
                   values.isRegularFile == true, values.isSymbolicLink != true,
                   (values.canonicalPath ?? file.standardizedFileURL.path) == path,
                   [.audio, .video, .image].contains(MediaType(file)),
                   source.accepts(MediaType(file)), scope.includes(file), try recordedArea(file) != .works,
                   try trashIdentityAllows(file) {
                    area = source.library
                    id = try register(file, in: source.library, tagOperation: &tagOperation)
                }
            }
            let key = original ?? "\(clip.track) · \(clip.start.map(String.init) ?? "?") f · \(index + 1)"
            let reason = clip.concern?.rawValue ?? (id == nil ? "登録フォルダ内に一致する原本なし" : nil)
            let item = SourceUse(id: key, path: original, asset: id, library: area,
                                 reason: reason, count: (found[key]?.count ?? 0) + 1)
            if let prior = found[key], prior.reason == nil { found[key]?.count = item.count }
            else { found[key] = item }
        }
        return found.values.map { saved[$0.id] ?? $0 }.sorted { $0.id < $1.id }
    }
}
