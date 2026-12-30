import Foundation

public enum FolderState: Equatable, Sendable {
    case unconfigured, ready, unavailable, unreadable
}

public struct ScanResult: Sendable {
    public let state: FolderState
    public private(set) var items: [Asset]
    public internal(set) var transferContext: CompanionTransferContext? = nil
    public internal(set) var workTransferContext: WorkTransferContext? = nil
    var workExportFiles: [URL] = []
    public internal(set) var trashConflicts: [URL] = []
    public internal(set) var materialGroups: [MaterialGroupSnapshot] = []

    /// 原本の移動を確認した行だけを、再走査失敗時の表示から外す。
    public mutating func removeMovedBodies(_ result: TrashResult, plan: TrashPlan) {
        let moved = result.movedAssetIDs(in: plan)
        materialGroups = materialGroups.map { $0.removingMoved(moved) }
        items = items.compactMap { asset in
            var item = asset
            if item.library == .works, item.work != nil {
                item.versions.removeAll { moved.contains($0.id) }
                guard !item.versions.isEmpty else { return nil }
                item.workFileGroups.removeAll { $0.version.map(moved.contains) == true }
                // 再走査失敗時にも確認済みの移動先を古い原本として開かない。
                let paths = Set(result.moved.map { $0.original.file.path })
                let common = [item.work?.cover].compactMap { $0 } + (item.work?.subtitles ?? []) + (item.work?.related ?? [])
                item.workTrashPending = Array(Set(item.workTrashPending + common.filter { paths.contains($0.path) }))
                return item
            }
            return moved.contains(item.id) ? nil : item
        }
    }

    public mutating func setRejected(_ value: Bool, id: Int64) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].take?.rejected = value
    }

    public mutating func setFavorite(_ value: Bool, id: Int64) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].favorite = value
    }
}

public enum MediaType: String, Codable, Sendable {
    case image, audio, video, timeline, other

    public init(_ file: URL) {
        switch file.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "gif", "tif", "tiff", "psd", "heic", "webp", "bmp": self = .image
        case "wav", "aiff", "aif", "mp3", "flac", "m4a", "ogg", "aac", "caf": self = .audio
        case "mov", "mp4", "m4v", "mkv", "avi", "mts", "mxf", "webm": self = .video
        case "drt": self = .timeline
        default: self = .other
        }
    }
}

public enum FolderError: Error {
    case invalidDirectory, duplicateDirectory
}

public extension LibraryFolders {
    /// ディスク上の表記で保存する。末尾のスラッシュは比較に含めない。
    mutating func choose(_ folder: URL, for library: Library) throws {
        guard folder.isFileURL else { throw FolderError.invalidDirectory }
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .canonicalPathKey])
        guard values.isDirectory == true else { throw FolderError.invalidDirectory }
        let actual = values.canonicalPath ?? folder.standardizedFileURL.path
        guard !paths.contains(where: { $0.key != library && $0.value == actual })
            else { throw FolderError.duplicateDirectory }
        paths[library] = actual
    }

    /// 入れ子のフォルダは最も深い設定に所属する。接続されていない場合も照合可能。
    func owner(of path: String) -> Library? {
        paths.filter { _, root in
            path == root || path.hasPrefix(root == "/" ? root : root + "/")
        }.max { $0.value.count < $1.value.count }?.key
    }
}

struct Inventory {
    let state: FolderState
    let files: [URL]
    var companionFiles: [URL] = []

    static func read(_ library: Library, folders: LibraryFolders, timelines: Bool = false) -> Self {
        guard let root = folders.paths[library] else { return Self(state: .unconfigured, files: []) }
        return readDirectory(URL(fileURLWithPath: root, isDirectory: true), library: library,
                             folders: folders, timelines: timelines, shallow: false)
    }

    /// 付属の照合に必要なのは同じ階層だけ。通常走査と同じ対象外条件で、祖先も確認する。
    static func readSiblings(of body: URL, in library: Library, folders: LibraryFolders, timelines: Bool = false) -> Self {
        guard let root = folders.paths[library] else { return Self(state: .unconfigured, files: []) }
        let directory = body.deletingLastPathComponent()
        guard folders.owner(of: directory.path) == library else {
            return Self(state: .unreadable, files: [])
        }
        var ancestor = directory
        do {
            while true {
                guard let values = try checkedDirectory(ancestor, extraKeys: [.isHiddenKey, .isPackageKey])
                else { return Self(state: .unreadable, files: []) }
                if ancestor.path == root { break }
                guard values.isHidden != true, !ancestor.lastPathComponent.hasPrefix("."),
                      values.isPackage != true, folders.owner(of: ancestor.path) == library
                else { return Self(state: .unreadable, files: []) }
                let parent = ancestor.deletingLastPathComponent()
                guard parent.path != ancestor.path else { return Self(state: .unreadable, files: []) }
                ancestor = parent
            }
        } catch CocoaError.fileReadNoSuchFile {
            return Self(state: .unavailable, files: [])
        } catch { return Self(state: .unreadable, files: []) }
        return readDirectory(directory, library: library, folders: folders, timelines: timelines, shallow: true)
    }

    /// 設定パスと実体のパスが異なる場合は、空の正常な走査として確定しない。
    /// URL のキャッシュを避け、祖先のリンク置換も通常走査と付属の局所走査で同じように拒否する。
    private static func checkedDirectory(_ directory: URL,
                                         extraKeys: Set<URLResourceKey> = []) throws -> URLResourceValues? {
        let current = URL(fileURLWithPath: directory.path, isDirectory: true)
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .canonicalPathKey]
        let values = try current.resourceValues(forKeys: keys.union(extraKeys))
        guard values.isDirectory == true, values.isSymbolicLink != true,
              (values.canonicalPath ?? current.resolvingSymlinksInPath().standardizedFileURL.path) == directory.path
        else { return nil }
        return values
    }

    private static func readDirectory(_ directory: URL, library: Library, folders: LibraryFolders,
                                      timelines: Bool, shallow: Bool) -> Self {
        do {
            guard try checkedDirectory(directory) != nil
            else { return Self(state: .unreadable, files: []) }
        } catch CocoaError.fileReadNoSuchFile {
            return Self(state: .unavailable, files: [])
        } catch {
            return Self(state: .unreadable, files: [])
        }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
        if shallow { options.insert(.skipsSubdirectoryDescendants) }
        var failed = false
        guard let walker = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys),
            options: options,
            errorHandler: { _, _ in failed = true; return false }
        ) else { return Self(state: .unreadable, files: []) }

        var found: [URL] = []
        var companions: [URL] = []
        do {
            for case let file as URL in walker {
                let values = try file.resourceValues(forKeys: keys)
                if values.isSymbolicLink == true { continue }
                if values.isDirectory == true {
                    if !shallow, folders.owner(of: file.path) != library { walker.skipDescendants() }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                guard folders.owner(of: file.path) == library else { continue }
                if CompanionPolicy(library: library)?.acceptsCompanion(file) == true {
                    companions.append(file)
                }
                let type = MediaType(file)
                if library == .materials ? type != .other : type == .video || (timelines && type == .timeline) {
                    found.append(file)
                }
            }
            // 列挙中の切断・祖先リンク置換も、部分的な一覧を確定させずに前の記録を保つ。
            if try checkedDirectory(directory) == nil { failed = true }
        } catch { failed = true }
        return failed ? Self(state: .unreadable, files: []) : Self(state: .ready, files: found, companionFiles: companions)
    }
}
