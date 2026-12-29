import Foundation

public struct WorkInfo: Codable, Equatable, Sendable {
    public var name: String
    public var memo = ""
    public var project = ""
    public var cover: URL?
    public var subtitles: [URL] = []
    public var related: [URL] = []

    public init(video: URL) { name = video.deletingPathExtension().lastPathComponent }
    public var hasProject: Bool { !project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

public enum WorkError: Error { case notVideo, otherLibrary, duplicate, invalidName }

public enum WorkFilter: String, CaseIterable, Codable, Sendable {
    case candidates = "未登録の動画"
    case noProject = "編集データ未登録"

    public func matches(_ asset: Asset) -> Bool {
        switch self {
        case .candidates: asset.work == nil
        case .noProject: asset.work?.hasProject == false
        }
    }
}

extension Catalog {
    func workList(_ scan: ScanResult) throws -> ScanResult {
        let registered = try works()
        let available = Set(scan.items.map(\.id))
        var output = [Asset]()
        for var item in try assets(in: .works) {
            if let work = registered[item.id] { item.work = work }
            else if !available.contains(item.id) { continue }
            output.append(item)
        }
        return ScanResult(state: scan.state, items: output)
    }

    /// ほかのライブラリの原本を作品に移し替えない。編集時にはオフラインの動画も許容する。
    @discardableResult
    public func saveWork(video: URL, info: WorkInfo, editing: Int64? = nil) throws -> Int64 {
        var detail = info
        detail.name = detail.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !detail.name.isEmpty else { throw WorkError.invalidName }
        let existing = try works()
        if let id = editing {
            guard existing[id] != nil, try assets(in: .works).contains(where: { $0.id == id && $0.file == video })
            else { throw CatalogError.unknownRecord }
            try writeWork(detail, id: id)
            return id
        }
        let canonical = try workFile(video)
        guard try !assets(in: .works).contains(where: { $0.file.path == canonical.path && existing[$0.id] != nil })
        else { throw WorkError.duplicate }
        return try registerWork(canonical, detail: detail)
    }

    func workFile(_ video: URL) throws -> URL {
        guard video.isFileURL, video.host?.isEmpty != false || video.host == "localhost", MediaType(video) == .video
        else { throw WorkError.notVideo }
        let values = try video.resourceValues(forKeys: [.canonicalPathKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw WorkError.notVideo }
        let file = URL(fileURLWithPath: values.canonicalPath ?? video.standardizedFileURL.path, isDirectory: false)
        if let owner = try folders().owner(of: file.path), owner != .works { throw WorkError.otherLibrary }
        if let known = try recordedArea(file), known != .works { throw WorkError.otherLibrary }
        return file
    }
}
