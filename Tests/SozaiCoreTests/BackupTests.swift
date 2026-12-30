import Foundation
import SozaiCore
import SQLite3
import Testing

@Test("別領域の復元で作品・規約・履歴と個人設定を保持し、切断時にも書き出せる")
func recoverCatalog() async throws {
    let a = TestStorage(), b = TestStorage()
    let fm = FileManager.default
    let domain = "test." + UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: domain))
    defer {
        try? a.remove()
        try? b.remove()
        settings.removePersistentDomain(forName: domain)
    }
    var book = SearchBook()
    try book.save(LibraryQuery(), name: "保存した検索", in: .materials)
    settings.set(try JSONEncoder().encode(book), forKey: "library.searches")
    settings.set(try JSONEncoder().encode(Shortcuts()), forKey: "keyboard.bindings.v1")
    settings.set(try JSONEncoder().encode(SidebarLayout()), forKey: "sidebar.layout")
    settings.set("dark", forKey: "appearance")
    settings.set(false, forKey: "compact.pin")
    settings.set("テスト専用", forKey: "other")
    let preferences = try PersonalSettings(settings)
    let file = try a.file("SSD/素材.wav")
    let source = file.deletingLastPathComponent()
    let video = try a.file("完成.mov")
    let db = try Catalog(locations: a.locations)
    var folders = LibraryFolders()
    try folders.choose(source, for: .materials)
    try await db.save(folders)
    let asset = try #require(try await db.scan(.materials).items.first?.id)
    let id = try await db.saveWork(video: video, info: WorkInfo(video: video))
    try await db.saveLicense(documented(), for: .asset(asset), confirming: true)
    let postingAsset = try #require(try await db.assets(in: .materials).first { $0.id == asset })
    _ = try await db.applyInfo([], posting: [PostingChange(asset: postingAsset,
        patch: .init(id: "smBackup", required: true, wording: "控えの表記"))])
    try await db.editUsage(id, action: .use(asset))
    let check = try await checkOf(db, id, .youtube)
    let entry = try await db.savePost(check, date: "2026-02-13", url: "https://example.invalid/watch", credits: "表記")
    let cache = try await db.preparePreviews()
    try Data([1]).write(to: cache.appending(path: "test"))
    let offline = a.root.appending(path: "off")
    try fm.moveItem(at: source, to: offline)
    let backup = a.root.appending(path: "控え", directoryHint: .isDirectory)
    try await db.backup(to: backup, preferences: preferences)
    #expect(try fm.contentsOfDirectory(atPath: backup.path).sorted() == [
        "Backup.json", "Folders.json", "Library.sqlite", "Settings.json"
    ])
    try await db.update(id: asset, source: "", note: "控え作成後")
    let parent = b.locations.support.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    try Catalog.restore(from: backup, into: parent)
    settings.removePersistentDomain(forName: domain)
    settings.set("グリッド", forKey: "takeLayout")
    #expect(throws: BackupError.incomplete) { try Catalog(locations: b.locations) }
    try Catalog.activateRestore(at: b.locations, defaults: settings)
    #expect(try PersonalSettings(settings) == preferences)
    #expect(settings.object(forKey: "other") == nil)
    settings.set("light", forKey: "appearance")
    try Catalog.activateRestore(at: b.locations, defaults: settings)
    #expect(settings.string(forKey: "appearance") == "light")
    let restored = try Catalog(locations: b.locations)
    #expect(try await restored.folders() == folders)
    #expect(try await restored.posts(version: id, platform: .youtube) == [entry])
    #expect(try await checkOf(restored, id, .youtube) == check)
    let disconnected = try await restored.scan(.materials)
    #expect(disconnected.state == .unavailable)
    #expect(disconnected.items.map(\.id) == [asset])
    #expect(disconnected.items.first?.appearances.map(\.work) == [id])
    #expect(disconnected.items.first?.posting.ids == ["smBackup"])
    #expect(disconnected.items.first?.posting.wordings == ["控えの表記"])
    try fm.moveItem(at: offline, to: source)
    let connected = try await restored.scan(.materials)
    #expect(connected.state == .ready && connected.items.first?.id == asset)
    #expect(connected.items.first?.note == "")
    #expect(try await db.assets(in: .materials).first?.note == "控え作成後")
    let emptyCache = try await restored.preparePreviews()
    #expect(try fm.contentsOfDirectory(atPath: emptyCache.path).isEmpty)
    #expect(try Data(contentsOf: file) == Data("original".utf8))
}

@Test("保存先の衝突、欠落、別の内容への差し替え、移動中の破損で現用の台帳や設定を置換しない")
func rejectBrokenBackup() async throws {
    let tmp = TestStorage()
    let domain = "test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer {
        try? tmp.remove()
        defaults.removePersistentDomain(forName: domain)
    }
    let db = try Catalog(locations: tmp.locations)
    let folder = tmp.root.appending(path: "backup", directoryHint: .isDirectory)
    let settings = try PersonalSettings(defaults)
    try await db.backup(to: folder, preferences: settings)
    let id = try await db.register(tmp.file("画像.png"), in: .materials)
    await #expect(throws: BackupError.occupied) { try await db.backup(to: folder, preferences: settings) }
    #expect(throws: BackupError.occupied) {
        try Catalog.restore(from: folder, into: tmp.locations.support.deletingLastPathComponent())
    }
    #expect(try await db.assets(in: .materials).map(\.id) == [id])
    let fm = FileManager.default
    let work = tmp.root.appending(path: "new")
    try fm.createDirectory(at: work, withIntermediateDirectories: false)
    let locations = StorageLocations(supportRoot: work, cacheRoot: work)
    let file = folder.appending(path: "Folders.json")
    let original = try Data(contentsOf: file)
    try fm.removeItem(at: file)
    #expect(throws: (any Error).self) { try Catalog.restore(from: folder, into: work) }
    try Data("{}".utf8).write(to: file)
    #expect(throws: BackupError.incomplete) { try Catalog.restore(from: folder, into: work) }
    #expect(try fm.contentsOfDirectory(atPath: work.path).isEmpty)
    try original.write(to: file)
    try Catalog.restore(from: folder, into: work)
    let marker = locations.support.appending(path: "Restore.json")
    let manifest = try Data(contentsOf: marker)
    try fm.removeItem(at: marker)
    defaults.set("light", forKey: "appearance")
    #expect(throws: BackupError.incomplete) { try Catalog.activateRestore(at: locations, defaults: defaults) }
    #expect(throws: BackupError.incomplete) { try Catalog(locations: locations) }
    #expect(defaults.string(forKey: "appearance") == "light")
    try manifest.write(to: marker)
    try Data([1]).write(to: locations.support.appending(path: "Library.sqlite"))
    #expect(throws: BackupError.incomplete) { try Catalog.activateRestore(at: locations, defaults: defaults) }
    #expect(defaults.string(forKey: "appearance") == "light")
    #expect(throws: BackupError.incomplete) { try Catalog(locations: locations) }
    #expect(try await db.assets(in: .materials).map(\.id) == [id])
}

@Test("移行途中の失敗で形式番号や列・メモを部分的に変更しない")
func migrationRollback() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    try FileManager.default.createDirectory(at: tmp.locations.support, withIntermediateDirectories: true)
    let db = tmp.locations.support.appending(path: "Library.sqlite")
    var handle: OpaquePointer?
    let opened = sqlite3_open(db.path, &handle)
    try #require(opened == SQLITE_OK)
    defer { sqlite3_close(handle) }
    let status = sqlite3_exec(handle, """
        CREATE TABLE assets(id INTEGER PRIMARY KEY, note TEXT, title TEXT);
        INSERT INTO assets VALUES(1,'残す','名前');
        PRAGMA user_version=1;
        """, nil, nil, nil)
    try #require(status == SQLITE_OK)
    #expect(throws: CatalogError.database(SQLITE_ERROR)) { try Catalog(locations: tmp.locations) }
    var statement: OpaquePointer?
    let query = "SELECT note FROM assets, pragma_user_version WHERE user_version = 1 AND (SELECT count(*) FROM pragma_table_info('assets')) = 3"
    let prepared = sqlite3_prepare_v2(handle, query, -1, &statement, nil)
    try #require(prepared == SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    let row = sqlite3_step(statement)
    try #require(row == SQLITE_ROW)
    #expect(String(cString: sqlite3_column_text(statement, 0)) == "残す")
}
