import Foundation
import SQLite3

public enum AudioProjectFormat: String, Sendable {
    case voicepeak = "VOICEPEAK"
    case voicevox = "VOICEVOX"
    case voiceger = "Voiceger Editor"
    case musicXML = "MusicXML"

    public init?(_ file: URL) {
        switch file.pathExtension.lowercased() {
        case "vpp": self = .voicepeak
        case "vvproj": self = .voicevox
        case "json" where file.lastPathComponent.lowercased().hasSuffix(".voiceger.json"): self = .voiceger
        case "musicxml", "mxl": self = .musicXML
        default: return nil
        }
    }
}

/// 仮題は名前の一致だけで完成作品に結び付けない。作品は登録済みの ID を参照する。
public struct ProductionWork: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let name: String
    public let video: URL
}

public struct AudioProject: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let file: URL
    public let format: AudioProjectFormat
    public let work: ProductionWork?
    public let draft: String
    public var production: String { work?.name ?? draft }
}

public enum ProductionChange: Sendable {
    case source(Asset?)
    case work(ProductionWork)
    case draft(String)
    case clearProduction
}

public enum ProductionError: Error, Equatable { case stale, invalid }

extension Catalog {
    public func productionWorks() throws -> [ProductionWork] {
        try productionWorkIndex(keepUnavailable: false).values.sorted { $0.id > $1.id }
    }

    /// 先頭の有効な版を選択時と再読込時に共用する。全版の復元待ちでも既存の関連は残す。
    private func productionWorkIndex(keepUnavailable: Bool) throws -> [Int64: ProductionWork] {
        let names = try works()
        let moved = Set(try trashMarkers().filter { $0.library == .works && $0.role == .body }.map(\.asset))
        let versions = Dictionary(grouping: try rawVersions(), by: \.work)
        var index = [Int64: ProductionWork]()
        for (id, list) in versions {
            let version = list.first { !moved.contains($0.id) } ?? (keepUnavailable ? list.first : nil)
            guard let name = names[id]?.name, let version else { continue }
            index[id] = ProductionWork(id: id, name: name, video: version.video)
        }
        return index
    }

    /// 台帳上の参照を表示する。親作品や原本が一時的に見えなくても関連先を別のファイルに変えない。
    func attachAudioProjects(to items: inout [Asset]) throws {
        guard !items.isEmpty else { return }
        let links = try db.query("SELECT audio, project FROM audio_sources") {
            (sqlite3_column_int64($0, 0), sqlite3_column_int64($0, 1))
        }
        let sources = Dictionary(uniqueKeysWithValues: links)
        let labels = try db.query("SELECT project, work, draft FROM project_productions") { row in
            let work: Int64? = sqlite3_column_type(row, 1) == SQLITE_NULL ? nil : sqlite3_column_int64(row, 1)
            return (sqlite3_column_int64(row, 0), (work, String(cString: sqlite3_column_text(row, 2))))
        }
        let titles = Dictionary(uniqueKeysWithValues: labels)
        let works = labels.contains { $0.1.0 != nil } ? try productionWorkIndex(keepUnavailable: true) : [:]
        var projects = [Int64: AudioProject]()
        func add(_ id: Int64, file: URL) {
            guard let format = AudioProjectFormat(file) else { return }
            let (workID, draft) = titles[id] ?? (nil, "")
            let work = workID.flatMap { works[$0] }
            projects[id] = AudioProject(id: id, file: file, format: format, work: work, draft: draft)
        }
        if items.first?.library == .works {
            guard !labels.isEmpty else { return }
            let rows = try db.query("""
                SELECT a.id, a.path FROM project_productions p JOIN assets a ON a.id=p.project
                WHERE p.work IS NOT NULL ORDER BY a.id
                """) { (sqlite3_column_int64($0, 0), String(cString: sqlite3_column_text($0, 1))) }
            for (id, path) in rows { add(id, file: URL(fileURLWithPath: path, isDirectory: false)) }
            let byWork = Dictionary(grouping: projects.values, by: { $0.work?.id })
            for i in items.indices {
                items[i].audioProjects = (byWork[items[i].id] ?? []).sorted { $0.id < $1.id }
            }
        } else {
            for item in items where item.media == .project { add(item.id, file: item.file) }
            for i in items.indices {
                let item = items[i]
                if let key = item.media == .project ? item.id : sources[item.id], let source = projects[key] {
                    items[i].audioProjects = [source]
                }
            }
        }
    }

    /// 一括変更は選択時の編集元・対象をすべて照合してから反映する。使用履歴と付属には触れない。
    public func changeProduction(_ targets: [Asset], to change: ProductionChange,
                                 claims: MaterialGroupClaims? = nil) throws {
        guard !targets.isEmpty, Set(targets.map(\.id)).count == targets.count else { throw ProductionError.invalid }
        try atomicEdit {
            if let claims { try verifyMaterialGroupClaims(claims) }
            let scope = try folders()
            let current = try Dictionary(uniqueKeysWithValues: assets(in: .materials).map { ($0.id, $0) })
            let moved = Set(try trashMarkers().filter { $0.role == .body }.map(\.asset))
            func validate(_ shown: Asset, as type: MediaType) throws {
                guard shown.library == .materials, shown.media == type else { throw ProductionError.invalid }
                guard let item = current[shown.id], item.file == shown.file, item.audioProjects == shown.audioProjects,
                      item.materialFolder != nil, item.materialFolder == shown.materialFolder, scope.includes(item.file),
                      !moved.contains(item.id), OriginalFiles.readableCanonical(item.file)
                else { throw ProductionError.stale }
            }
            switch change {
            case .source(let project):
                if let project { try validate(project, as: .project) }
                for audio in targets {
                    try Task.checkCancellation()
                    try validate(audio, as: .audio)
                    if let project {
                        _ = try db.query("INSERT OR REPLACE INTO audio_sources(audio,project) VALUES(?,?)",
                                         [String(audio.id), String(project.id)]) { _ in () }
                    } else {
                        _ = try db.query("DELETE FROM audio_sources WHERE audio=?", [String(audio.id)]) { _ in () }
                    }
                }
            case .work, .draft, .clearProduction:
                var work = "", title = ""
                if case .work(let selected) = change {
                    guard try productionWorks().contains(selected) else { throw ProductionError.stale }
                    work = String(selected.id)
                } else if case .draft(let input) = change {
                    title = input.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !title.isEmpty, !title.contains("\0") else { throw ProductionError.invalid }
                }
                for project in targets {
                    try Task.checkCancellation()
                    try validate(project, as: .project)
                    if case .clearProduction = change {
                        _ = try db.query("DELETE FROM project_productions WHERE project=?", [String(project.id)]) { _ in () }
                    } else {
                        _ = try db.query("""
                            INSERT OR REPLACE INTO project_productions(project,work,draft) VALUES(?,NULLIF(?,''),?)
                            """, [String(project.id), work, title]) { _ in () }
                    }
                }
            }
        }
    }
}
