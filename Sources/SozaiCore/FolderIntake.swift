import Darwin
import Foundation

extension InboxCopy {
    /// exFAT 等で排他的な名前変更ができない場合、セット全体を二重に置かずに取り込む。
    static func needsDirectoryReservation(_ directory: URL) -> Bool {
        struct VolumeInfo {
            var length: UInt32 = 0
            var capabilities = vol_capabilities_attr_t()
        }
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.volattr = ATTR_VOL_INFO | UInt32(ATTR_VOL_CAPABILITIES)
        var info = VolumeInfo()
        guard getattrlist(directory.path, &request, &info, MemoryLayout<VolumeInfo>.size, 0) == 0 else {
            return false
        }
        // vol_capabilities_set_t の第2要素は VOL_CAPABILITIES_INTERFACES。
        let flag = UInt32(VOL_CAP_INT_RENAME_EXCL)
        return info.capabilities.valid.1 & flag != 0 && info.capabilities.capabilities.1 & flag == 0
    }

    /// 作成済みのディレクトリには入らない。最上位だけを非表示にし、検査後に公開する。
    static func copyDirectoryExclusive(_ source: URL, to final: URL,
                                       beforeReveal: () throws -> Void = {}) throws -> IntakeResult {
        let parent = final.deletingLastPathComponent()
        let parentID = try DiskIdentity(parent)
        var directories = [(URL, DiskIdentity)]()
        var files = [(URL, ExportStamp, DiskIdentity)]()

        func check(_ folder: URL, _ id: DiskIdentity) throws {
            guard try DiskIdentity(folder) == id else { throw IntakeError.changed }
        }

        func copy(_ from: URL, _ to: URL) throws {
            try Task.checkCancellation()
            let fromID = try DiskIdentity(from)
            let children = try FileManager.default.contentsOfDirectory(at: from, includingPropertiesForKeys: nil)
            if mkdir(to.path, 0o700) != 0 {
                if errno == EEXIST { throw IntakeError.groupCollision }
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let toID = try DiskIdentity(to)
            directories.append((to, toID))
            if to == final, chflags(to.path, UInt32(UF_HIDDEN)) != 0 {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }

            for child in children {
                try Task.checkCancellation()
                try check(from, fromID)
                try check(to, toID)
                let values = try child.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey])
                guard values.isSymbolicLink != true else { throw IntakeError.unsupported }
                let dest = to.appendingPathComponent(child.lastPathComponent, isDirectory: values.isDirectory == true)
                if values.isDirectory == true {
                    try copy(child, dest)
                } else if values.isRegularFile == true {
                    let original = try ExportStamp(child)
                    let (stamp, identity) = try copyExclusive(child, to: dest)
                    files.append((dest, stamp, identity))
                    guard try ExportStamp(child) == original else { throw IntakeError.changed }
                } else {
                    throw IntakeError.unsupported
                }
            }
            try check(from, fromID)
            let current = try FileManager.default.contentsOfDirectory(atPath: from.path)
            guard Set(current) == Set(children.map(\.lastPathComponent)) else { throw IntakeError.changed }
        }

        do {
            try copy(source, final)
            try beforeReveal()
            try Task.checkCancellation()
            try check(parent, parentID)
            for (dir, id) in directories { try check(dir, id) }
            for (file, stamp, id) in files {
                try check(file, id)
                guard try ExportStamp(file) == stamp else { throw IntakeError.changed }
            }
            guard chflags(final.path, 0) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return .copied
        } catch {
            // 作成後に加わったファイルを巻き込まないよう、ディレクトリは空の場合だけ外す。
            guard (try? DiskIdentity(parent)) == parentID else { throw IntakeError.rollbackIncomplete }
            var incomplete = false
            for (file, stamp, id) in files.reversed() {
                if (try? DiskIdentity(file)) != id || (try? ExportStamp(file)) != stamp || unlink(file.path) != 0 {
                    incomplete = true
                }
            }
            for (folder, id) in directories.reversed() {
                guard (try? DiskIdentity(folder)) == id else { incomplete = true; continue }
                if rmdir(folder.path) != 0 {
                    incomplete = true
                    if folder == final { _ = chflags(folder.path, 0) }
                }
            }
            if incomplete { throw IntakeError.rollbackIncomplete }
            if error as? IntakeError == .groupCollision { return .collision }
            throw error
        }
    }
}
