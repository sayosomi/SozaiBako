import Darwin
import Foundation

/// メニューを開いた時点の通常ファイルを固定する。正規の原本へのリンク・置き換えは受け入れない。
private struct OpeningIdentity: Equatable, Sendable {
    let object: TrashObjectIdentity
    let size: Int64
    let modifiedSeconds: Int64
    let modifiedNanos: Int64
    let changedSeconds: Int64
    let changedNanos: Int64

    init?(_ file: URL) {
        guard OriginalFiles.readable(file),
              let values = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.canonicalPathKey]),
              (values.canonicalPath ?? file.resolvingSymlinksInPath().standardizedFileURL.path) == file.path else { return nil }
        var value = stat()
        guard lstat(file.path, &value) == 0, value.st_mode & S_IFMT == S_IFREG else { return nil }
        object = TrashObjectIdentity(value)
        size = value.st_size
        modifiedSeconds = Int64(value.st_mtimespec.tv_sec)
        modifiedNanos = Int64(value.st_mtimespec.tv_nsec)
        changedSeconds = Int64(value.st_ctimespec.tv_sec)
        changedNanos = Int64(value.st_ctimespec.tv_nsec)
    }
}

@MainActor
public protocol FileOpeningWorkspace {
    func defaultApplication(for file: URL) -> URL?
    func applications(for file: URL) -> [URL]
    func reveal(_ files: [URL])
    func open(_ file: URL, in application: URL) async throws
}

public enum FileOpeningMode: Equatable, Sendable {
    case finder
    case defaultApplication
    case application(URL)
}

public struct FileOpeningResult: Equatable, Sendable {
    public let file: URL
    public let error: String?
}

public struct FileOpeningReport: Equatable, Sendable {
    public let results: [FileOpeningResult]
    public var succeeded: Int { results.filter { $0.error == nil }.count }
    public var failures: [FileOpeningResult] { results.filter { $0.error != nil } }
}

/// 型や関連付けを変更しない、明示したファイル URL のみの起動計画。
public struct FileOpeningPlan: Sendable {
    private struct Entry: Sendable {
        let file: URL
        let identity: OpeningIdentity?
        var current: Bool { identity != nil && OpeningIdentity(file) == identity }
    }
    private let entries: [Entry]
    private let finderFolder: URL?
    public var files: [URL] { entries.map(\.file) }

    public init(files: [URL], unavailable: Set<URL> = [], collapsedGroup: MaterialGroupSnapshot? = nil) {
        var paths = Set<String>()
        entries = files.filter { paths.insert($0.path).inserted }.map { Entry(file: $0, identity: unavailable.contains($0) ? nil : OpeningIdentity($0)) }
        // 組全体を表示するときだけ、Finder で実際のフォルダを選択する。
        if let group = collapsedGroup, let folder = files.first?.deletingLastPathComponent(),
           group.record.name == folder.lastPathComponent, group.record.members.count == entries.count,
           Set(group.members.map(\.file)) == Set(files),
           group.members.allSatisfy({ $0.file.deletingLastPathComponent() == folder && $0.materialFolder != folder.path }) {
            finderFolder = folder
        } else { finderFolder = nil }
    }

    public var unavailable: [URL] { entries.filter { !$0.current }.map(\.file) }

    /// 開ける本体だけを対象に、macOS が全ファイルに提示するアプリの共通部分を使う。
    @MainActor
    public func applications(using workspace: any FileOpeningWorkspace) -> [URL] {
        let available = entries.filter(\.current)
        guard let first = available.first else { return [] }
        var choices = Set(workspace.applications(for: first.file))
        for item in available.dropFirst() { choices.formIntersection(workspace.applications(for: item.file)) }
        return choices.sorted {
            let comparison = $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent)
            return comparison == .orderedSame ? $0.path < $1.path : comparison == .orderedAscending
        }
    }

    @MainActor
    public func perform(_ mode: FileOpeningMode, using workspace: any FileOpeningWorkspace) async -> FileOpeningReport {
        let unavailable = "原本が未接続・欠落、または変更されています。再読み込みしてください。"
        if mode == .finder {
            let readable = entries.filter(\.current).map(\.file)
            if let finderFolder, readable.count == entries.count { workspace.reveal([finderFolder]) }
            else if !readable.isEmpty { workspace.reveal(readable) }
            let paths = Set(readable.map(\.path))
            return FileOpeningReport(results: entries.map { FileOpeningResult(file: $0.file, error: paths.contains($0.file.path) ? nil : unavailable) })
        }
        var results: [FileOpeningResult] = []
        for item in entries {
            guard item.current else { results.append(FileOpeningResult(file: item.file, error: unavailable)); continue }
            let application: URL?
            switch mode {
            case .defaultApplication: application = workspace.defaultApplication(for: item.file)
            case .application(let selected): application = workspace.applications(for: item.file).contains(selected) ? selected : nil
            case .finder: application = nil
            }
            guard let application else {
                results.append(FileOpeningResult(file: item.file, error: "対応するアプリケーションがありません。"))
                continue
            }
            // macOS に渡す直前にも同じ原本か確かめる。
            guard item.current else { results.append(FileOpeningResult(file: item.file, error: unavailable)); continue }
            do {
                try await workspace.open(item.file, in: application)
                results.append(FileOpeningResult(file: item.file, error: nil))
            } catch {
                results.append(FileOpeningResult(file: item.file, error: "開けませんでした： " + error.localizedDescription))
            }
        }
        return FileOpeningReport(results: results)
    }
}
