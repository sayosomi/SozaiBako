import Darwin
import Foundation
import SQLite3

public struct MissingMaterial: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let file: URL
    fileprivate let root: String
    fileprivate let directory: TrashObjectIdentity
    fileprivate let ancestor: TrashObjectIdentity

    /// ENOENT は親の切断やリンク切れでも起こる。最も近い現存の親と登録先の両方を確かめる。
    fileprivate static func inspect(_ id: Int64, file: URL, root: String) -> Self? {
        guard file.path != root, file.standardizedFileURL.path == file.path,
              TrashFileIdentity.missing(file) else { return nil }
        var parent = file.deletingLastPathComponent()
        while parent.path != root && TrashFileIdentity.missing(parent) {
            guard parent.path != "/" else { return nil }
            parent.deleteLastPathComponent()
        }
        guard let ancestor = readableDirectory(parent, for: file),
              let directory = readableDirectory(URL(fileURLWithPath: root, isDirectory: true)),
              TrashFileIdentity.missing(file) else { return nil }
        return Self(id: id, file: file, root: root, directory: directory, ancestor: ancestor)
    }

    /// 登録先が /Volumes 自体でも、元のパスに対応するマウントが必要。
    static func volumeCovers(_ path: String, mount: String?) -> Bool {
        guard path.hasPrefix("/Volumes/") else { return true }
        guard let mount, mount.hasPrefix("/Volumes/") else { return false }
        return path == mount || path.hasPrefix(mount + "/")
    }

    fileprivate static func readableDirectory(_ folder: URL, for file: URL? = nil) -> TrashObjectIdentity? {
        var value = stat()
        guard let values = try? Inventory.checkedDirectory(folder, extraKeys: [.volumeURLKey]),
              lstat(folder.path, &value) == 0, value.st_mode & S_IFMT == S_IFDIR,
              access(folder.path, R_OK | X_OK) == 0 else { return nil }
        // 外したディスクのマウント先に空のディレクトリが残っていても対象にしない。
        guard volumeCovers((file ?? folder).path, mount: values.volume?.path) else { return nil }
        return TrashObjectIdentity(value)
    }
}

public struct MissingMaterialReview: Sendable {
    public let items: [MissingMaterial]
    public let skippedFolders: [String]
}

public enum MissingMaterialError: Error { case stale }

extension Catalog {
    func unregisteredMaterialIDs() throws -> Set<Int64> {
        Set(try db.query("SELECT asset FROM unregistered_materials") { sqlite3_column_int64($0, 0) })
    }

    /// 通常走査と同じ読み取り判定を使う。プレビューで新着・ゴミ箱の記録を更新しない。
    public func missingMaterials() throws -> MissingMaterialReview {
        let scope = try folders()
        let inventory = Inventory.read(.materials, folders: scope)
        let skipped = scope.materialPaths.filter {
            inventory.materialStates[$0] != .ready ||
                MissingMaterial.readableDirectory(URL(fileURLWithPath: $0, isDirectory: true)) == nil
        }
        let held = Set(try trashMarkers().map(\.asset))
        let present = Set(inventory.files.map(\.path))
        let rows = try db.query("""
            SELECT id, path FROM assets WHERE area='materials'
            AND id NOT IN (SELECT asset FROM unregistered_materials) ORDER BY path
            """) { (sqlite3_column_int64($0, 0), String(cString: sqlite3_column_text($0, 1))) }
        var items = [MissingMaterial]()
        for (id, path) in rows {
            try Task.checkCancellation()
            guard !held.contains(id), !present.contains(path),
                  let (source, root) = scope.location(of: path), source == .materials,
                  !skipped.contains(root) else { continue }
            let file = URL(fileURLWithPath: path, isDirectory: false)
            guard source.accepts(MediaType(file)), scope.includes(file),
                  let item = MissingMaterial.inspect(id, file: file, root: root) else { continue }
            items.append(item)
        }
        return MissingMaterialReview(items: items, skippedFolders: skipped)
    }

    public func unregisterMissingMaterials(_ selected: [MissingMaterial], confirmed: Bool = false) throws {
        guard confirmed, !selected.isEmpty else { return }
        let latest = try Dictionary(uniqueKeysWithValues: missingMaterials().items.map { ($0.id, $0) })
        guard Set(selected.map(\.id)).count == selected.count,
              selected.allSatisfy({ latest[$0.id] == $0 }) else { throw MissingMaterialError.stale }
        try atomicEdit {
            let scope = try folders()
            let held = Set(try trashMarkers().map(\.asset))
            for item in selected {
                try Task.checkCancellation()
                guard !held.contains(item.id), let (source, root) = scope.location(of: item.file.path),
                      source == .materials, root == item.root, scope.includes(item.file),
                      MissingMaterial.inspect(item.id, file: item.file, root: root) == item
                else { throw MissingMaterialError.stale }
                let result = try db.query("""
                    INSERT OR IGNORE INTO unregistered_materials(asset)
                    SELECT id FROM assets WHERE area='materials' AND id=? AND path=? RETURNING asset
                    """, [String(item.id), item.file.path]) { sqlite3_column_int64($0, 0) }
                guard result == [item.id] else { throw MissingMaterialError.stale }
            }
        }
    }
}
