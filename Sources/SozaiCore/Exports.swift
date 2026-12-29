import Foundation
import SQLite3

public struct ExportReport: Sendable {
    public internal(set) var changed = [Int64]()
    public internal(set) var conflicts = [URL]()
    public internal(set) var incomplete = [URL]()
    public internal(set) var retry = false
    public init() {}
}

/// URL のキャッシュを使わず、置き換えと追記を区別する。
struct ExportStamp: Codable, Equatable, Sendable {
    let path: String
    let inode: UInt64
    let modified: Date
    let bytes: UInt64

    init(_ file: URL) throws {
        path = file.path
        let value = try FileManager.default.attributesOfItem(atPath: path)
        guard value[.type] as? FileAttributeType == .typeRegular,
              let number = value[.systemFileNumber] as? NSNumber, let size = value[.size] as? NSNumber,
              let date = value[.modificationDate] as? Date else { throw CatalogError.invalidFile }
        inode = number.uint64Value
        modified = date
        bytes = size.uint64Value
    }

    var url: URL { URL(fileURLWithPath: path, isDirectory: false) }
}

struct ExportPair: Codable, Equatable, Sendable {
    let video: ExportStamp
    let timeline: ExportStamp
    var manual: Bool?

    func unchanged() -> Bool {
        (try? ExportStamp(video.url)) == video && (try? ExportStamp(timeline.url)) == timeline
    }
}

extension Catalog {
    func recordExport(_ pair: ExportPair?, version: Int64) throws {
        let value = try pair.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? ""
        _ = try db.query("INSERT OR REPLACE INTO exports(version,pair) VALUES(?,?)",
                         [String(version), value]) { _ in () }
    }

    func confirmExport(video: URL, drt: URL?, version: Int64) throws {
        let choice = drt.flatMap { file in
            try? ExportPair(video: ExportStamp(video), timeline: ExportStamp(file), manual: true)
        }
        try recordExport(choice, version: version)
    }

    private func explicitlyChosen(_ videos: [URL], timelines: [URL], versions: [WorkVersion]) throws -> Bool {
        for version in versions where videos.contains(where: { $0.path == version.video.path }) {
            guard let drt = version.drt, timelines.contains(where: { $0.path == drt.path }),
                  let value = try exportRecord(version.id), !value.isEmpty else { continue }
            let pair = try JSONDecoder().decode(ExportPair.self, from: Data(value.utf8))
            if pair.manual == true && pair.unchanged() { return true }
        }
        return false
    }

    func exportRecord(_ version: Int64) throws -> String? {
        try db.query("SELECT pair FROM exports WHERE version=?", [String(version)]) { row in
            String(cString: sqlite3_column_text(row, 0))
        }.first
    }

    private enum Decision { case process, skip, conflict }

    private func decision(_ pair: ExportPair, versions: [WorkVersion]) throws -> Decision {
        let file = pair.timeline.url
        let current = versions.first { $0.video.path == pair.video.path }
        if versions.contains(where: { $0.drt?.path == file.path && $0.id != current?.id }) { return .conflict }
        guard let current else { return .process }
        let value = try exportRecord(current.id)
        if current.drt == nil { return value == "" ? .skip : .process }
        guard current.drt?.path == file.path else { return .conflict }
        guard let value, !value.isEmpty else { return .process }
        let old = try JSONDecoder().decode(ExportPair.self, from: Data(value.utf8))
        if pair.video == old.video && pair.timeline == old.timeline { return .skip }
        // 一方だけの再出力では、以前のタイムラインと新しい動画を組み合わせない。
        return old.timeline != pair.timeline && old.video != pair.video ? .process : .conflict
    }

    public func detectExports() async throws -> ExportReport {
        try await detectExports { try await Task.sleep(for: .seconds(2)) }
    }

    func detectExports(settle: @Sendable () async throws -> Void) async throws -> ExportReport {
        let scope = try folders()
        var result = ExportReport()
        let inventory = Inventory.read(.works, folders: scope, timelines: true)
        guard inventory.state == .ready else { return result }
        let versions = try rawVersions()
        let groups = Dictionary(grouping: inventory.files, by: { $0.deletingPathExtension().path })
        var pending = [ExportPair]()
        for group in groups.values {
            try Task.checkCancellation()
            let videos = group.filter { MediaType($0) == .video }
            let timelines = group.filter { MediaType($0) == .timeline }
            guard let video = videos.first, let drt = timelines.first else { continue }
            guard videos.count == 1, timelines.count == 1 else {
                if try !explicitlyChosen(videos, timelines: timelines, versions: versions) {
                    result.conflicts.append(drt)
                }
                continue
            }
            guard let pair = try? ExportPair(video: ExportStamp(video), timeline: ExportStamp(drt))
            else { result.incomplete.append(drt); continue }
            switch try decision(pair, versions: versions) {
            case .skip: continue
            case .conflict: result.conflicts.append(drt)
            case .process: pending.append(pair)
            }
        }
        guard !pending.isEmpty else { return result }
        try await settle()
        for pair in pending {
            try Task.checkCancellation()
            let video = pair.video.url, drt = pair.timeline.url
            guard pair.unchanged() else { result.retry = true; continue }
            do {
                _ = try validateTimeline(drt)
                _ = try workFile(video)
                _ = try TimelineArchive.sequence(drt)
                _ = try await VideoInfo.read(video)
            } catch {
                try Task.checkCancellation()
                result.incomplete.append(drt)
                continue
            }
            try Task.checkCancellation()
            guard scope == (try folders()), pair.unchanged(), uniquePair(video, drt: drt) else {
                result.retry = true
                continue
            }
            // 待機中に版を手で変更した場合にも、最新の関連付けを優先する。
            let latest = try rawVersions()
            switch try decision(pair, versions: latest) {
            case .skip: continue
            case .conflict: result.conflicts.append(drt)
            case .process:
                let current = latest.first { $0.video.path == video.path }
                result.changed.append(try link(pair, version: current))
            }
        }
        return result
    }

    private func uniquePair(_ video: URL, drt: URL) -> Bool {
        let directory = video.deletingLastPathComponent()
        guard let names = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles
        ) else { return false }
        let matches = names.filter {
            guard $0.deletingPathExtension().path == video.deletingPathExtension().path,
                  [.video, .timeline].contains(MediaType($0)),
                  let values = try? $0.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
            return values.isRegularFile == true && values.isSymbolicLink != true
        }
        return Set(matches.map(\.path)) == [video.path, drt.path]
    }

    private func link(_ pair: ExportPair, version: WorkVersion?) throws -> Int64 {
        try db.execute("BEGIN IMMEDIATE")
        do {
            let id: Int64
            if let version {
                id = version.id
                _ = try db.query("UPDATE versions SET drt=? WHERE id=?", [pair.timeline.path, String(id)]) { _ in () }
            } else {
                id = try register(pair.video.url, in: .works)
                try writeWork(WorkInfo(video: pair.video.url), id: id, inserting: true)
                try insertVersion(id, work: id, name: "完成版", drt: pair.timeline.url)
            }
            try recordExport(pair, version: id)
            try Task.checkCancellation()
            try db.execute("COMMIT")
            return id
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }
}
