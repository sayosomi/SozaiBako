import Foundation
import SQLite3

public struct PostRecord: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public let workTitle: String
    public let versionName: String
    public let date: String
    public let url: String
    public let credits: String
    public let recorded: Date
    public let check: PublicationCheck
}

public enum PostError: Error { case stale }

extension Catalog {
    /// 編集中の案とは別に、その時点の条件・候補・確認結果を含む控えを追記する。
    @discardableResult
    public func savePost(_ check: PublicationCheck, date: String, url: String, credits: String) throws -> PostRecord {
        let date = try AssetField.acquired.normalized(date)
        guard !date.isEmpty else { throw InfoError.date }
        let url = try AssetField.source.normalized(url)
        guard !url.isEmpty else { throw InfoError.source }
        guard let version = try versionList().first(where: { $0.id == check.version }),
              let title = try works()[version.work]?.name, check == version.checks[check.platform] else {
            throw PostError.stale
        }
        let record = PostRecord(id: UUID(), workTitle: title, versionName: version.name, date: date,
                                url: url, credits: credits, recorded: Date(), check: check)
        let json = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
        _ = try db.query("INSERT INTO posts(version,platform,info) VALUES(?,?,?)",
                         [String(check.version), check.platform.rawValue, json]) { _ in () }
        return record
    }

    public func posts(version: Int64, platform: Platform) throws -> [PostRecord] {
        try db.query("SELECT info FROM posts WHERE version=? AND platform=? ORDER BY id DESC",
                     [String(version), platform.rawValue]) { row in
            let json = String(cString: sqlite3_column_text(row, 0))
            return try JSONDecoder().decode(PostRecord.self, from: Data(json.utf8))
        }
    }
}
