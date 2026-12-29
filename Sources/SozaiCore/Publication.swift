import Foundation
import SQLite3

public enum Platform: String, CaseIterable, Codable, Sendable {
    case youtube = "YouTube", niconico = "ニコニコ", x = "X"
}

public extension SourceUse {
    func licenseKey(version: Int64) -> LicenseKey {
        if let asset { return .asset(asset) }
        // 旧形式にだけ識別子がない。別版や同じ場所の別名とは共有しない。
        let key = supplement?.uuidString ?? "\(id.utf8.count)-\(id)-\(name)"
        return .supplement("\(version)-\(key)")
    }
}

public struct PublicationItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String { source.id }
    public let source: SourceUse
    public let license: LicenseRecord?
    public let checked: Date?
    public var state: ReviewState { license?.state ?? .unknown }
}

public struct PublicationCheck: Codable, Equatable, Sendable {
    public let version: Int64
    public let platform: Platform
    public let warning: String?
    public let candidates: [SourceUse]
    public let items: [PublicationItem]
    public var outstanding: [PublicationItem] { items.filter { $0.checked == nil } }
    public var needsReview: Bool { warning != nil || !candidates.isEmpty || !outstanding.isEmpty }
}

private struct ReviewMark: Codable {
    let date: Date
    let revision: UUID
    let key: String
    let pair: ExportPair?
    let edit: Date?

    func applies(_ version: WorkVersion, source: SourceUse, record: LicenseRecord?) -> Bool {
        record?.state == .checked && revision == record?.revision &&
        key == source.licenseKey(version: version.id).raw &&
        pair?.video == version.history.pair?.video && pair?.timeline == version.history.pair?.timeline &&
        edit == version.history.edits?[source.id]?.changed
    }
}

extension Catalog {
    private func reviewMarks() throws -> [Int64: [Platform: [String: ReviewMark]]] {
        let rows = try db.query("SELECT version,platform,source,info FROM review_marks") { row in
            func text(_ index: Int32) -> String { String(cString: sqlite3_column_text(row, index)) }
            guard let platform = Platform(rawValue: text(1)) else { throw CatalogError.invalidRow }
            let mark = try JSONDecoder().decode(ReviewMark.self, from: Data(text(3).utf8))
            return (sqlite3_column_int64(row, 0), platform, text(2), mark)
        }
        var index = [Int64: [Platform: [String: ReviewMark]]]()
        for (id, platform, source, mark) in rows { index[id, default: [:]][platform, default: [:]][source] = mark }
        return index
    }

    public func versionList() throws -> [WorkVersion] {
        let book = try licenses(), marks = try reviewMarks()
        return try versionsWithUsage().map { version in
            var result = version
            let history = version.history
            let warning = history.warning ?? (history.recorded == nil && history.used.isEmpty ? "履歴未登録" : nil)
            for platform in Platform.allCases {
                let entries = history.used.map { use in
                    let license = book.effective(use.licenseKey(version: version.id))
                    let mark = marks[version.id]?[platform]?[use.id]
                    let applies = mark?.applies(version, source: use, record: license) == true
                    return PublicationItem(source: use, license: license, checked: applies ? mark?.date : nil)
                }
                result.checks[platform] = PublicationCheck(version: version.id, platform: platform,
                    warning: warning, candidates: history.pending, items: entries)
            }
            return result
        }
    }

    public func review(_ check: PublicationCheck, item: PublicationItem, checked: Bool) throws {
        guard let version = try versionList().first(where: { $0.id == check.version }),
              let current = version.checks[check.platform], current == check, current.items.contains(item),
              let record = item.license, record.state == .checked else { throw LicenseError.incomplete }
        let keys = [String(check.version), check.platform.rawValue, item.id]
        guard checked else {
            _ = try db.query("DELETE FROM review_marks WHERE version=? AND platform=? AND source=?", keys) { _ in () }
            return
        }
        guard current.warning == nil else { throw LicenseError.incomplete }
        let mark = ReviewMark(date: Date(), revision: record.revision, key: item.source.licenseKey(version: version.id).raw,
                              pair: version.history.pair, edit: version.history.edits?[item.id]?.changed)
        let json = String(decoding: try JSONEncoder().encode(mark), as: UTF8.self)
        _ = try db.query("INSERT OR REPLACE INTO review_marks(version,platform,source,info) VALUES(?,?,?,?)",
                         keys + [json]) { _ in () }
    }
}

public extension LibraryQuery {
    /// 絞り込みに合う版を優先する。現在の版も対象なら切り替えない。
    func firstReview(in item: Asset, preferred: Int64?) -> PublicationCheck? {
        guard workFilter == .review || uncheckedPlatform != nil else { return nil }
        let platforms = uncheckedPlatform.map { [$0] } ?? Platform.allCases
        let ordered = item.versions.filter { $0.id == preferred } + item.versions.filter { $0.id != preferred }
        for version in ordered {
            for platform in platforms {
                if let check = version.checks[platform], check.needsReview { return check }
            }
        }
        return nil
    }
}
