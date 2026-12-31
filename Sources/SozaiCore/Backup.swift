import CryptoKit
import Foundation
import SQLite3

/// アプリ自身が保存した設定だけを控える。別の環境で未設定だった項目も再現する。
public struct PersonalSettings: Codable, Equatable, Sendable {
    private let shortcuts: Shortcuts?
    private let sidebar: SidebarLayout?
    private let searches: SearchBook?
    private let appearance: String?
    private let takes: String?
    private let pin: Bool?
    private let compactFrame: String?
    private let normalFrame: String?

    public init(_ defaults: UserDefaults) throws {
        func read<T: Decodable>(_ key: String) throws -> T? {
            try defaults.data(forKey: key).map { try JSONDecoder().decode(T.self, from: $0) }
        }
        shortcuts = try read("keyboard.bindings.v1")
        sidebar = try read("sidebar.layout")
        searches = try read("library.searches")
        appearance = defaults.string(forKey: "appearance")
        takes = defaults.string(forKey: "takeLayout")
        pin = defaults.object(forKey: "compact.pin") as? Bool
        compactFrame = defaults.string(forKey: "compact.frame")
        normalFrame = defaults.string(forKey: "normal.frame")
    }

    fileprivate func apply(to defaults: UserDefaults) throws {
        let encoder = JSONEncoder()
        let keys = try shortcuts.map(encoder.encode)
        let layout = try sidebar.map(encoder.encode)
        let book = try searches.map(encoder.encode)
        defaults.set(keys, forKey: "keyboard.bindings.v1")
        defaults.set(layout, forKey: "sidebar.layout")
        defaults.set(book, forKey: "library.searches")
        defaults.set(appearance, forKey: "appearance")
        defaults.set(takes, forKey: "takeLayout")
        defaults.set(pin, forKey: "compact.pin")
        defaults.set(compactFrame, forKey: "compact.frame")
        defaults.set(normalFrame, forKey: "normal.frame")
    }
}

public enum BackupError: Error { case incomplete, occupied, unsupported }

private struct Contents: Codable {
    static let files = ["Library.sqlite", "Folders.json", "Settings.json"]
    let format: Int
    let hashes: [Data]

    static func checksums(in folder: URL) throws -> [Data] {
        try files.map { name in
            let file = folder.appending(path: name)
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { throw BackupError.incomplete }
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            var digest = SHA256()
            while let bytes = try handle.read(upToCount: 1024 * 1024), !bytes.isEmpty {
                digest.update(data: bytes)
            }
            return Data(digest.finalize())
        }
    }

    static func validate(_ folder: URL, marker: String) throws -> PersonalSettings {
        let decoder = JSONDecoder()
        let list = try decoder.decode(Self.self, from: Data(contentsOf: folder.appending(path: marker)))
        guard list.format == 1 else { throw BackupError.unsupported }
        guard try checksums(in: folder) == list.hashes else { throw BackupError.incomplete }
        _ = try decoder.decode(LibraryFolders.self, from: Data(contentsOf: folder.appending(path: "Folders.json")))
        let database = try Database(file: folder.appending(path: "Library.sqlite"), readOnly: true)
        let version = try database.query("PRAGMA user_version") { sqlite3_column_int($0, 0) }
        guard version == [3] || version == [4] || version == [5] || version == [6] || version == [7] || version == [8] || version == [9] || version == [10] || version == [11] || version == [12] || version == [13] else { throw BackupError.unsupported }
        let result = try database.query("PRAGMA integrity_check") { String(cString: sqlite3_column_text($0, 0)) }
        let broken = try database.query("PRAGMA foreign_key_check") { _ in true }
        guard result == ["ok"], broken.isEmpty else { throw BackupError.incomplete }
        return try decoder.decode(PersonalSettings.self, from: Data(contentsOf: folder.appending(path: "Settings.json")))
    }

    static func create(_ folder: URL, marker: String, copy: (URL) throws -> Void) throws {
        let result = try InboxCopy.publish(folder) { stage in
            try FileManager.default.createDirectory(at: stage, withIntermediateDirectories: false,
                                                     attributes: [.posixPermissions: 0o700])
            try copy(stage)
            _ = try validate(stage, marker: marker)
        }
        guard result == .copied else { throw BackupError.occupied }
    }
}

extension Catalog {
    private func snapshot(_ file: URL) throws {
        let copy = try Database(file: file)
        guard let job = sqlite3_backup_init(copy.handle, "main", db.handle, "main") else {
            throw CatalogError.database(sqlite3_errcode(copy.handle))
        }
        let step = sqlite3_backup_step(job, -1)
        let finish = sqlite3_backup_finish(job)
        guard step == SQLITE_DONE else { throw CatalogError.database(step) }
        guard finish == SQLITE_OK else { throw CatalogError.database(finish) }
    }

    /// 台帳と確定済みのフォルダ設定を同じ actor の 1 回の処理で書き出す。
    public func backup(to folder: URL, preferences: PersonalSettings) throws {
        guard folder.isFileURL else { throw CatalogError.invalidFile }
        try Contents.create(folder, marker: "Backup.json") { temp in
            try snapshot(temp.appending(path: "Library.sqlite"))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(folders()).write(to: temp.appending(path: "Folders.json"))
            try encoder.encode(preferences).write(to: temp.appending(path: "Settings.json"))
            let contents = try Contents(format: 1, hashes: Contents.checksums(in: temp))
            try encoder.encode(contents).write(to: temp.appending(path: "Backup.json"))
        }
    }

    /// 別の場所へ検証済みのフォルダを作る。開いている台帳と設定は変更しない。
    public static func restore(from folder: URL, into parent: URL) throws {
        guard folder.isFileURL, parent.isFileURL else { throw CatalogError.invalidFile }
        let destination = parent.appending(path: "SozaiCho", directoryHint: .isDirectory)
        try Contents.create(destination, marker: "Restore.json") { temp in
            for name in Contents.files + ["Backup.json"] {
                let file = folder.appending(path: name)
                let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { throw BackupError.incomplete }
                let target = temp.appending(path: name == "Backup.json" ? "Restore.json" : name)
                try FileManager.default.copyItem(at: file, to: target)
            }
        }
    }

    /// 復元用コピーを所定の位置に置いたときだけ、画面生成前に一度実行する。
    public static func activateRestore(at locations: StorageLocations, defaults: UserDefaults) throws {
        let folder = locations.support
        let marker = folder.appending(path: "Restore.json")
        let settings = folder.appending(path: "Settings.json")
        let fm = FileManager.default
        guard fm.fileExists(atPath: marker.path) else {
            if fm.fileExists(atPath: settings.path) { throw BackupError.incomplete }
            return
        }
        let preferences = try Contents.validate(folder, marker: "Restore.json")
        guard fm.isWritableFile(atPath: folder.path) else { throw BackupError.incomplete }
        // 設定を保存するまで検証情報を保つ。中断後も再検証して同じ設定を適用できる。
        try preferences.apply(to: defaults)
        guard defaults.synchronize() else { throw BackupError.incomplete }
        try fm.removeItem(at: marker)
        try fm.removeItem(at: settings)
    }
}
