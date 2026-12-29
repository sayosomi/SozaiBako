import Darwin
import Foundation

public enum IntakeResult: Equatable, Sendable {
    case copied, existing, collision
}

public enum IntakeError: Error {
    case unconfigured, invalidDestination, unsupported, separateLibrary, recursiveCopy
}

extension Catalog {
    /// 1 回に 1 ファイルまたは 1 セットを確定する。登録はバッチ終了後の通常の走査に任せる。
    public func accept(_ original: URL) throws -> IntakeResult {
        try Task.checkCancellation()
        let folders = try folders()
        guard let root = folders.paths[.materials] else { throw IntakeError.unconfigured }
        let destination = URL(fileURLWithPath: root, isDirectory: true)
        let target = try destination.resourceValues(forKeys: [.isDirectoryKey, .canonicalPathKey, .isSymbolicLinkKey])
        guard target.isDirectory == true, target.isSymbolicLink != true,
              (target.canonicalPath ?? destination.standardizedFileURL.path) == root
        else { throw IntakeError.invalidDestination }

        let fm = FileManager.default
        guard original.isFileURL, original.host?.isEmpty != false || original.host == "localhost"
        else { throw IntakeError.unsupported }
        let input = URL(fileURLWithPath: original.path)
        let values = try input.resourceValues(forKeys: [
            .canonicalPathKey, .isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey
        ])
        let directory = values.isDirectory == true
        guard values.isSymbolicLink != true, values.isHidden != true, values.isPackage != true,
              directory || (values.isRegularFile == true && MediaType(input) != .other)
        else { throw IntakeError.unsupported }
        let path = values.canonicalPath ?? input.standardizedFileURL.path
        let source = URL(fileURLWithPath: path, isDirectory: directory)
        if let owner = folders.owner(of: path) {
            guard owner == .materials else { throw IntakeError.separateLibrary }
            return .existing
        }
        if directory, folders.paths.values.contains(where: { $0.hasPrefix(path == "/" ? path : path + "/") }) {
            throw IntakeError.recursiveCopy
        }

        let final = destination.appendingPathComponent(source.lastPathComponent, isDirectory: directory)
        // 録画などの参照先が一時的に消えても、その場所を別のセットで作り直さない。
        let sensitive = try destination.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        func key(_ path: String) -> String {
            sensitive.volumeSupportsCaseSensitiveNames == true
                ? path : path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        }
        let end = key(final.path)
        for (other, path) in folders.paths where other != .materials {
            let reserved = key(path)
            if reserved == end || reserved.hasPrefix(end + "/") { throw IntakeError.separateLibrary }
        }
        if fm.fileExists(atPath: final.path) {
            let keys = try final.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if !directory, keys.isRegularFile == true, keys.isSymbolicLink != true,
               fm.contentsEqual(atPath: path, andPath: final.path) { return .existing }
            return .collision
        }

        return try InboxCopy.publish(final) { try fm.copyItem(at: source, to: $0) }
    }
}

enum InboxCopy {
    /// 未完了のコピーは一覧から見えない。確定時も他のアプリが先に作った同名ファイルを置換しない。
    static func publish(_ final: URL, copying: (URL) throws -> Void) throws -> IntakeResult {
        let destination = final.deletingLastPathComponent()
        let fm = FileManager.default
        let stage = destination.appendingPathComponent(".sozaicho-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let partial = stage.appendingPathComponent("payload", isDirectory: final.hasDirectoryPath)
        try copying(partial)
        try Task.checkCancellation()
        let status = renamex_np(partial.path, final.path, UInt32(RENAME_EXCL))
        guard status == 0 else {
            let code = errno
            if code == EEXIST || code == ENOTEMPTY { return .collision }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return .copied
    }
}
