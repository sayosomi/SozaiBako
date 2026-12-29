import Foundation
import SozaiCore
import Testing

struct TestStorage {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var locations: StorageLocations {
        StorageLocations(supportRoot: root.appending(path: "support"),
                         cacheRoot: root.appending(path: "cache"))
    }

    func remove() throws { try FileManager.default.removeItem(at: root) }

    func file(_ name: String) throws -> URL {
        let url = root.appending(path: name, directoryHint: .notDirectory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data("original".utf8).write(to: url)
        return url
    }
}

@Test("同名別パスと同じファイルの再検出を区別し、再起動とキャッシュ消去後も入力を保持")
func persistedMetadata() async throws {
    let storage = TestStorage()
    defer { try? storage.remove() }
    let a = try storage.file("素材A/花 '春'.png")
    let b = try storage.file("素材B/花 '春'.png")
    let note = "挿絵に使う\n'引用' 🌷"
    let source = "https://example.invalid/demo"
    let settings = LibraryFolders(paths: [.materials: storage.root.path])
    let firstID: Int64
    do {
        let db = try Catalog(locations: storage.locations)
        let empty = try await db.folders()
        #expect(empty.paths.isEmpty)
        try await db.save(settings)
        firstID = try await db.register(a, in: .materials)
        let second = try await db.register(b, in: .materials)
        #expect(firstID != second)
        try await db.update(id: firstID, source: source, note: note)
        let cache = try await db.preparePreviews()
        try Data([1, 2, 3]).write(to: cache.appending(path: "preview"))
    }
    try FileManager.default.removeItem(at: storage.locations.previews)
    let reopened = try Catalog(locations: storage.locations)
    let again = try await reopened.register(a, in: .materials)
    #expect(again == firstID)
    let rows = try await reopened.assets(in: .materials)
    // macOS では一時フォルダの /var と /private/var が同じ場所を指す。
    func fileNumber(_ url: URL) throws -> UInt64 {
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        return try #require(attrs[.systemFileNumber] as? NSNumber).uint64Value
    }
    let originalFiles = try [a, b].map(fileNumber)
    let registeredFiles = try rows.map { try fileNumber($0.file) }
    #expect(registeredFiles == originalFiles)
    #expect(rows.map(\.file.lastPathComponent) == [a.lastPathComponent, b.lastPathComponent])
    #expect(rows.map(\.note) == [note, ""])
    #expect(rows.map(\.source) == [source, ""])
    let restored = try await reopened.folders()
    #expect(restored == settings)
    let cache = try await reopened.preparePreviews()
    #expect(try FileManager.default.contentsOfDirectory(atPath: cache.path).isEmpty)
    #expect(try Data(contentsOf: a) == Data("original".utf8))
}

@Test("設定が壊れた場合は空の設定で上書きしない")
func damagedSettings() async throws {
    let storage = TestStorage()
    defer { try? storage.remove() }
    let db = try Catalog(locations: storage.locations)
    let file = storage.locations.support.appending(path: "Folders.json")
    let bytes = Data("{".utf8)
    try bytes.write(to: file)
    await #expect(throws: DecodingError.self) { _ = try await db.folders() }
    #expect(try Data(contentsOf: file) == bytes)
}

@Test("ファイル以外のURLと存在しない記録の更新を拒否")
func badRecord() async throws {
    let storage = TestStorage()
    defer { try? storage.remove() }
    let db = try Catalog(locations: storage.locations)
    let url = try #require(URL(string: "https://example.invalid/asset"))
    await #expect(throws: CatalogError.invalidFile) { try await db.register(url, in: .materials) }
    await #expect(throws: CatalogError.unknownRecord) { try await db.update(id: 7, source: "", note: "") }
    let result = try await db.assets(in: .materials)
    #expect(result.isEmpty)
}

@Test("大小文字の扱いをファイルシステムに合わせ、同一実体ならメモを維持")
func filesystemSpelling() async throws {
    let storage = TestStorage()
    defer { try? storage.remove() }
    let first = try storage.file("素材/ボイス A.png")
    let other = first.deletingPathExtension().appendingPathExtension("PNG")
    let same = FileManager.default.fileExists(atPath: other.path)
    if !same { _ = try storage.file("素材/ボイス A.PNG") }

    let db = try Catalog(locations: storage.locations)
    let id = try await db.register(first, in: .materials)
    try await db.update(id: id, source: "", note: "元のメモ")
    let detected = try await db.register(other, in: .materials)
    let rows = try await db.assets(in: .materials)
    #expect((id == detected) == same)
    #expect(rows.count == (same ? 1 : 2))
    #expect(rows.first?.note == "元のメモ")
}
