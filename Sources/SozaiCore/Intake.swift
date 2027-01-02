import Darwin
import Foundation

public enum IntakeResult: Equatable, Sendable {
    case copied, existing, collision
}

public enum IntakeError: Error, Equatable {
    case unconfigured, invalidDestination, unsupported, separateLibrary, recursiveCopy
    case changed, ambiguousCompanions, groupCollision, rollbackIncomplete
}

struct IntakeSource {
    let file: URL
    let directory: Bool

    init(_ original: URL, allowCompanion: Bool = false) throws {
        guard original.isFileURL, original.host?.isEmpty != false || original.host == "localhost"
        else { throw IntakeError.unsupported }
        let input = URL(fileURLWithPath: original.path)
        let values = try input.resourceValues(forKeys: [
            .canonicalPathKey, .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey
        ])
        directory = values.isDirectory == true
        guard values.isSymbolicLink != true, values.isHidden != true, values.isPackage != true,
              directory || (values.isRegularFile == true && (MediaType(input) != .other
                    || (allowCompanion && CompanionPolicy.audio.acceptsCompanion(input))))
        else { throw IntakeError.unsupported }
        let path = values.canonicalPath ?? input.resolvingSymlinksInPath().standardizedFileURL.path
        file = URL(fileURLWithPath: path, isDirectory: directory)
    }
}

struct IntakeDestination {
    let folder: URL
    let folders: LibraryFolders
    let sensitive: Bool

    init(_ folders: LibraryFolders) throws {
        self.folders = folders
        guard let root = folders.paths[.materials] else { throw IntakeError.unconfigured }
        folder = URL(fileURLWithPath: root, isDirectory: true)
        let target = try folder.resourceValues(forKeys: [.isDirectoryKey, .canonicalPathKey, .isSymbolicLinkKey,
                                                         .volumeSupportsCaseSensitiveNamesKey])
        guard target.isDirectory == true, target.isSymbolicLink != true,
              (target.canonicalPath ?? folder.resolvingSymlinksInPath().standardizedFileURL.path) == root
        else { throw IntakeError.invalidDestination }
        sensitive = target.volumeSupportsCaseSensitiveNames == true
    }

    func key(_ path: String) -> String {
        sensitive ? path : path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
    }

    func reserve(_ source: URL, directory: Bool) throws -> URL {
        let final = folder.appendingPathComponent(source.lastPathComponent, isDirectory: directory)
        let end = key(final.path)
        for path in folders.allPaths where path != folder.path {
            let reserved = key(path)
            if reserved == end || reserved.hasPrefix(end + "/") { throw IntakeError.separateLibrary }
        }
        if !directory, MediaType(final) != .other, !folders.includes(final) { throw IntakeError.unsupported }
        return final
    }

    func exists(_ url: URL) throws -> Bool {
        var information = stat()
        if lstat(url.path, &information) == 0 { return true }
        if errno == ENOENT { return false }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    func pair(for source: URL) throws -> IntakeCopyPair {
        let final = try reserve(source, directory: false)
        let stamp = try ExportStamp(source)
        guard try exists(final) else {
            return IntakeCopyPair(source: source, final: final, existing: false, stamp: stamp)
        }
        let values = try final.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .canonicalPathKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              FileManager.default.contentsEqual(atPath: source.path, andPath: final.path)
        else { throw IntakeError.groupCollision }
        let actual = URL(fileURLWithPath: values.canonicalPath ?? final.standardizedFileURL.path, isDirectory: false)
        guard folders.owner(of: actual.path) == .materials else { throw IntakeError.separateLibrary }
        return IntakeCopyPair(source: source, final: actual, existing: true, stamp: stamp)
    }
}

extension Catalog {
    /// 1 回に 1 ファイルまたは 1 セットを確定する。登録はバッチ終了後の通常の走査に任せる。
    public func accept(_ original: URL) throws -> IntakeResult {
        try Task.checkCancellation()
        let folders = try folders()
        let fm = FileManager.default
        let source = try IntakeSource(original)
        let path = source.file.path
        if let owner = folders.owner(of: path) {
            guard owner == .materials else { throw IntakeError.separateLibrary }
            guard source.directory || folders.includes(source.file) else { throw IntakeError.unsupported }
            return .existing
        }
        let destination = try IntakeDestination(folders)
        if source.directory, folders.allPaths.contains(where: { $0.hasPrefix(path == "/" ? path : path + "/") }) {
            throw IntakeError.recursiveCopy
        }
        if !source.directory, CompanionPolicy.audio.acceptsBody(source.file) {
            return try acceptAudioOnly(source.file, folders: folders)
        }
        let final = try destination.reserve(source.file, directory: source.directory)
        if try destination.exists(final) {
            let keys = try final.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if !source.directory, keys.isRegularFile == true, keys.isSymbolicLink != true,
               fm.contentsEqual(atPath: path, andPath: final.path) { return .existing }
            return .collision
        }
        if source.directory, InboxCopy.needsDirectoryReservation(destination.folder) {
            return try InboxCopy.copyDirectoryExclusive(source.file, to: final)
        }
        return try InboxCopy.publish(final) { try fm.copyItem(at: source.file, to: $0) }
    }
}

enum InboxCopy {
    /// 隠し領域に準備し、確定時も他のアプリが先に作った同名ファイルを置換しない。
    static func publish(_ final: URL, copying: (URL) throws -> Void) throws -> IntakeResult {
        let destination = final.deletingLastPathComponent()
        let fm = FileManager.default
        let stage = destination.appendingPathComponent(".sozaicho-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let partial = stage.appendingPathComponent("payload", isDirectory: final.hasDirectoryPath)
        try copying(partial)
        try Task.checkCancellation()
        do { _ = try install(partial, at: final) }
        catch IntakeError.groupCollision { return .collision }
        return .copied
    }

    // exFAT では RENAME_EXCL が使えない。通常の rename は競合時に上書きするため、
    // 通常ファイルのみ最終名を排他的に作成し、その記述子にコピーする。
    private static func install(_ partial: URL, at final: URL) throws -> (ExportStamp, DiskIdentity)? {
        if renamex_np(partial.path, final.path, UInt32(RENAME_EXCL)) == 0 { return nil }
        let code = errno
        if code == EEXIST || code == ENOTEMPTY { throw IntakeError.groupCollision }
        guard (code == ENOTSUP || code == EOPNOTSUPP), !final.hasDirectoryPath else {
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return try copyExclusive(partial, to: final)
    }

    @discardableResult
    static func copyExclusive(_ partial: URL, to final: URL) throws -> (ExportStamp, DiskIdentity) {
        let input = open(partial.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard input >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(input) }
        var original = stat()
        guard fstat(input, &original) == 0, original.st_mode & S_IFMT == S_IFREG else { throw IntakeError.changed }
        let output = open(final.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard output >= 0 else {
            if errno == EEXIST { throw IntakeError.groupCollision }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(output) }
        func ownsDestination() -> Bool {
            var fd = stat(), path = stat()
            return fstat(output, &fd) == 0 && lstat(final.path, &path) == 0 &&
                fd.st_dev == path.st_dev && fd.st_ino == path.st_ino
        }
        do {
            guard fcopyfile(input, output, nil, copyfile_flags_t(COPYFILE_ALL)) == 0, fsync(output) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            try Task.checkCancellation()
            let identity = try DiskIdentity(final)
            let stamp = try ExportStamp(final)
            guard ownsDestination(), stamp.inode == identity.inode,
                  FileManager.default.contentsEqual(atPath: partial.path, andPath: final.path),
                  try ExportStamp(final) == stamp, ownsDestination()
            else { throw IntakeError.changed }
            return (stamp, identity)
        } catch {
            guard ownsDestination() else { throw IntakeError.rollbackIncomplete }
            do { try FileManager.default.removeItem(at: final) }
            catch { throw IntakeError.rollbackIncomplete }
            throw error
        }
    }

    struct DiskIdentity: Equatable {
        let volume: Int
        let inode: UInt64

        init(_ url: URL) throws {
            var attributes = stat()
            guard lstat(url.path, &attributes) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            volume = Int(attributes.st_dev)
            inode = UInt64(attributes.st_ino)
        }
    }

    /// すべてを隠し作業領域に書いて検査してから、付属→本体の順に排他的に公開する。
    /// 公開中の失敗は、この処理が置いた同じ実体だけを取り消す。
    static func publishGroup(_ pairs: [IntakeCopyPair], beforePublish: () throws -> Void,
                             afterPublish: () throws -> Void,
                             copying: (URL, URL) throws -> Void) throws -> IntakeResult {
        guard let destination = pairs.first?.final.deletingLastPathComponent() else { return .existing }
        let fm = FileManager.default
        let rootIdentity = try DiskIdentity(destination)
        let stage = destination.appendingPathComponent(".sozaicho-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        let stageIdentity = try DiskIdentity(stage)
        defer {
            if (try? DiskIdentity(destination)) == rootIdentity, (try? DiskIdentity(stage)) == stageIdentity {
                try? fm.removeItem(at: stage)
            }
        }
        func checkDestination() throws {
            guard (try? DiskIdentity(destination)) == rootIdentity, (try? DiskIdentity(stage)) == stageIdentity
            else { throw IntakeError.changed }
        }
        var staged: [(URL, URL, ExportStamp, DiskIdentity)] = []
        var published: [(URL, ExportStamp, DiskIdentity)] = []
        for (index, pair) in pairs.enumerated() {
            try Task.checkCancellation()
            try checkDestination()
            let partial = stage.appendingPathComponent(String(index), isDirectory: false)
            try copying(pair.source, partial)
            guard try ExportStamp(pair.source) == pair.stamp,
                  fm.contentsEqual(atPath: pair.source.path, andPath: partial.path) else { throw IntakeError.changed }
            staged.append((partial, pair.final, try ExportStamp(partial), try DiskIdentity(partial)))
        }
        try beforePublish()
        do {
            for (partial, final, stamp, identity) in staged {
                try Task.checkCancellation()
                try checkDestination()
                guard try DiskIdentity(partial) == identity, try ExportStamp(partial) == stamp
                else { throw IntakeError.changed }
                let (publishedStamp, publishedID) = try install(partial, at: final) ?? (stamp, identity)
                published.append((final, publishedStamp, publishedID))
            }
            try Task.checkCancellation()
            try checkDestination()
            try afterPublish()
            return .copied
        } catch {
            var incomplete = false
            for (file, stamp, identity) in published.reversed() {
                guard (try? DiskIdentity(destination)) == rootIdentity,
                      (try? DiskIdentity(file)) == identity, let current = try? ExportStamp(file),
                      current.inode == stamp.inode, current.modified == stamp.modified, current.bytes == stamp.bytes
                else {
                    // 別の処理に置き換えられたファイルは触らない。
                    incomplete = true
                    continue
                }
                do { try fm.removeItem(at: file) } catch { incomplete = true }
            }
            if incomplete { throw IntakeError.rollbackIncomplete }
            throw error
        }
    }

}
