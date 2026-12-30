import Foundation

public struct WorkInfo: Codable, Equatable, Sendable {
    public var name: String
    public var memo = ""
    public var project = ""
    public var cover: URL?
    public var subtitles: [URL] = []
    public var related: [URL] = []

    public init(video: URL) { name = video.deletingPathExtension().lastPathComponent }
    public var hasProject: Bool {
        let value = project.trimmingCharacters(in: .whitespacesAndNewlines)
        return !value.isEmpty && !value.lowercased().hasSuffix(".drt")
    }
}

public enum WorkError: Error { case notVideo, otherLibrary, duplicate, invalidName, invalidProject }

public enum WorkFilter: String, CaseIterable, Codable, Sendable {
    case candidates = "未登録の動画"
    case review = "公開前の要確認"
    case noHistory = "履歴未登録"
    case noProject = "編集データ未登録"

    public func matches(_ asset: Asset) -> Bool {
        switch self {
        case .candidates: asset.work == nil
        case .review: asset.versions.contains { $0.checks.values.contains(where: \.needsReview) }
        case .noHistory: asset.versions.contains { $0.history.recorded == nil && $0.history.used.isEmpty }
        case .noProject: asset.work?.hasProject == false
        }
    }
}

extension Catalog {
    func workTransferContext(versions: [WorkVersion], folders: LibraryFolders, ignoringIntent: String? = nil) throws -> WorkTransferContext {
        let records = try Dictionary(uniqueKeysWithValues: versions.compactMap { version in
            try exportRecord(version.id).map { (version.id, $0) }
        })
        return try WorkTransferContext(folders: folders, versions: versions, records: records,
                                       pending: Set(trashMarkers().filter { ignoringIntent == nil || $0.operation != ignoringIntent }.map { $0.file.path }))
    }

    func workList(_ scan: ScanResult) throws -> ScanResult {
        let registered = try works()
        let versions = try versionList()
        let scope = try folders()
        let extraConflicts = try reconcileWorkTrashOutsideInventory(state: scan.state, folders: scope)
        let marks = try trashMarkers().filter { $0.library == .works }
        let hidden = Set(marks.filter { $0.role == .body }.map(\.asset))
        let grouped = Dictionary(grouping: versions.filter { !hidden.contains($0.id) }, by: \.work)
        let context = try workTransferContext(versions: versions, folders: scope)
        let candidates = ExportCandidates.grouped(scan.workExportFiles)
        let availablePaths = Set(scan.workExportFiles.map(\.path))
        func group(_ video: URL) -> WorkFileGroup {
            if scope.owner(of: video.path) != .works { return context.current(video) }
            return context.group(for: video, candidates: candidates[ExportCandidates.key(video)],
                                 inventoryReady: scan.state == .ready && availablePaths.contains(video.path))
        }
        let attached = Set(versions.map(\.id))
        let available = Set(scan.items.map(\.id))
        var output = [Asset]()
        for var item in try assets(in: .works) {
            if let work = registered[item.id] {
                item.work = work
                item.versions = grouped[item.id] ?? []
                // 全版が移動待ちなら作品行を隠す。台帳・履歴・親 ID は保持する。
                guard !item.versions.isEmpty else { continue }
                let common = marks.filter { $0.asset == item.id && [.cover, .subtitle, .related].contains($0.role) }
                item.workTrashPending = Array(Set(common.map(\.file))).sorted { $0.path < $1.path }
            } else if !available.contains(item.id) || attached.contains(item.id) || hidden.contains(item.id) { continue }
            item.workFileGroups = (item.versions.isEmpty ? [item.file] : item.versions.map(\.video)).map(group)
            output.append(item)
        }
        return ScanResult(state: scan.state, items: output, workTransferContext: context, trashConflicts: Array(Set(scan.trashConflicts + extraConflicts)).sorted { $0.path < $1.path }, rootStates: scan.rootStates)
    }

    /// ほかのライブラリの原本を作品に移し替えない。編集時にはオフラインの動画も許容する。
    @discardableResult
    public func saveWork(video: URL, info: WorkInfo, editing: Int64? = nil) throws -> Int64 {
        var detail = info
        detail.name = detail.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !detail.name.isEmpty else { throw WorkError.invalidName }
        if detail.project.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().hasSuffix(".drt") {
            throw WorkError.invalidProject
        }
        if let id = editing {
            let existing = try works()
            guard existing[id] != nil, try assets(in: .works).contains(where: { $0.id == id && $0.file == video })
            else { throw CatalogError.unknownRecord }
            try writeWork(detail, id: id)
            return id
        }
        let canonical = try workFile(video)
        guard try !rawVersions().contains(where: { $0.video.path == canonical.path })
        else { throw WorkError.duplicate }
        return try registerWork(canonical, detail: detail)
    }

    func workFile(_ video: URL) throws -> URL {
        guard video.isFileURL, video.host?.isEmpty != false || video.host == "localhost", MediaType(video) == .video
        else { throw WorkError.notVideo }
        let values = try video.resourceValues(forKeys: [.canonicalPathKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw WorkError.notVideo }
        let file = URL(fileURLWithPath: values.canonicalPath ?? video.standardizedFileURL.path, isDirectory: false)
        guard try trashIdentityAllows(file) else { throw WorkError.notVideo }
        if let owner = try folders().owner(of: file.path), owner != .works { throw WorkError.otherLibrary }
        if let known = try recordedArea(file), known != .works { throw WorkError.otherLibrary }
        return file
    }
}
