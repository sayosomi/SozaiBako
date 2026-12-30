import Foundation

public enum FolderState: Equatable, Sendable {
    case unconfigured, ready, unavailable, unreadable
}

public struct ScanResult: Sendable {
    public let state: FolderState
    public private(set) var items: [Asset]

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
        let directory = URL(fileURLWithPath: root, isDirectory: true)
        do {
            guard try directory.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true
            else { return Self(state: .unreadable, files: []) }
        } catch CocoaError.fileReadNoSuchFile {
            return Self(state: .unavailable, files: [])
        } catch {
            return Self(state: .unreadable, files: [])
        }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey]
        var failed = false
        guard let walker = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles, .skipsPackageDescendants],
            errorHandler: { _, _ in failed = true; return false }
        ) else { return Self(state: .unreadable, files: []) }

        var found: [URL] = []
        var companions: [URL] = []
        do {
            for case let file as URL in walker {
                let values = try file.resourceValues(forKeys: keys)
                if values.isSymbolicLink == true { continue }
                if values.isDirectory == true {
                    if folders.owner(of: file.path) != library { walker.skipDescendants() }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                guard folders.owner(of: file.path) == library else { continue }
                if library == .materials, CompanionRole(rawValue: file.pathExtension.lowercased()) != nil {
                    companions.append(file)
                }
                let type = MediaType(file)
                if library == .materials ? type != .other : type == .video || (timelines && type == .timeline) {
                    found.append(file)
                }
            }
        } catch { failed = true }
        return failed ? Self(state: .unreadable, files: []) : Self(state: .ready, files: found, companionFiles: companions)
    }
}
