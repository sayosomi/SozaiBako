import AVFoundation
import SQLite3

public struct WorkVersion: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let work: Int64
    public let video: URL
    public let name: String
    public let drt: URL?
    public internal(set) var history = UsageHistory()
    public internal(set) var checks = [Platform: PublicationCheck]()
}

public extension Asset {
    /// 表示・検索・受け渡しの版を同じ規則で選ぶ。
    func activeVersion(preferred id: Int64?) -> WorkVersion? {
        versions.first { $0.id == id } ?? versions.first
    }
}

public struct VideoInfo: Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let seconds: Double
    public let frames: Double

    public static func read(_ video: URL) async throws -> Self {
        let source = AVURLAsset(url: video)
        guard let track = try await source.loadTracks(withMediaType: .video).first
        else { throw CocoaError(.fileReadCorruptFile) }
        let size = try await VideoResolution.read(track)
        let duration = try await source.load(.duration).seconds
        guard duration.isFinite, duration > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let rate = try? await track.load(.nominalFrameRate)
        return Self(width: size.width, height: size.height,
                    seconds: duration, frames: duration * Double(rate ?? 0))
    }
}

public enum VersionError: Error { case invalidTimeline, duplicateTimeline }

extension Catalog {
    func versionsWithUsage() throws -> [WorkVersion] {
        let history = try usageReports(), edits = try usageEdits()
        return try rawVersions().map { version in
            var value = version
            value.history = history[version.id] ?? UsageHistory()
            value.history.edits = edits[version.id]
            return value
        }
    }

    func rawVersions() throws -> [WorkVersion] {
        try db.query("""
            SELECT v.id,v.work,a.path,v.name,v.drt FROM versions v JOIN assets a ON v.id=a.id
            ORDER BY v.work,(v.id=v.work) DESC,v.id
            """) { row in
                guard let file = sqlite3_column_text(row, 2), let name = sqlite3_column_text(row, 3),
                      let timeline = sqlite3_column_text(row, 4) else { throw CatalogError.invalidRow }
                let path = String(cString: timeline)
                return WorkVersion(id: sqlite3_column_int64(row, 0), work: sqlite3_column_int64(row, 1),
                                   video: URL(fileURLWithPath: String(cString: file), isDirectory: false),
                                   name: String(cString: name),
                                   drt: path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: false))
            }
    }

    func insertVersion(_ id: Int64, work: Int64, name: String, drt: URL?) throws {
        let rows = try db.query("""
            INSERT INTO versions(id,work,name,drt) VALUES(?,?,?,?) ON CONFLICT(id) DO NOTHING RETURNING id
            """, [String(id), String(work), name, drt?.path ?? ""]) { sqlite3_column_int64($0, 0) }
        guard rows.first == id else { throw WorkError.duplicate }
    }

    func validateTimeline(_ file: URL) throws -> URL {
        guard file.isFileURL, file.pathExtension.lowercased() == "drt" else { throw VersionError.invalidTimeline }
        let values = try file.resourceValues(forKeys: [.canonicalPathKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw VersionError.invalidTimeline }
        let path = values.canonicalPath ?? file.standardizedFileURL.path
        let result = URL(fileURLWithPath: path, isDirectory: false)
        guard try trashIdentityAllows(result) else { throw VersionError.invalidTimeline }
        if let area = try folders().owner(of: path), area != .works { throw VersionError.invalidTimeline }
        if let area = try recordedArea(result), area != .works { throw VersionError.invalidTimeline }
        return result
    }

    @discardableResult
    public func saveVersion(work: Int64, video: URL, name: String, drt: URL?, editing: Int64? = nil,
                            preserveTimeline: Bool = false) throws -> Int64 {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.contains("\0") else { throw WorkError.invalidName }
        let all = try rawVersions()
        guard all.contains(where: { $0.work == work }) else { throw CatalogError.unknownRecord }
        let current = all.first { $0.work == work && $0.id == editing }
        let requested = preserveTimeline && editing != nil ? current?.drt : drt
        let timeline = requested == current?.drt ? requested : try requested.map(validateTimeline)
        if let timeline, all.contains(where: { $0.drt == timeline && $0.id != editing }) {
            throw VersionError.duplicateTimeline
        }
        if let editing {
            guard current?.video == video else { throw CatalogError.unknownRecord }
            try db.execute("BEGIN IMMEDIATE")
            do {
                if !preserveTimeline {
                    try confirmExport(video: video, drt: timeline, version: editing)
                }
                let rows = try db.query("UPDATE versions SET name=?,drt=? WHERE id=? AND work=? RETURNING id",
                                        [title, timeline?.path ?? "", String(editing), String(work)]) {
                    sqlite3_column_int64($0, 0)
                }
                guard rows.first == editing else { throw CatalogError.unknownRecord }
                try db.execute("COMMIT")
                return editing
            } catch {
                try db.execute("ROLLBACK")
                throw error
            }
        }
        let file = try workFile(video)
        try db.execute("BEGIN IMMEDIATE")
        do {
            let id = try register(file, in: .works)
            try insertVersion(id, work: work, name: title, drt: timeline)
            if timeline != nil { try confirmExport(video: file, drt: timeline, version: id) }
            try db.execute("COMMIT")
            return id
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }
}
