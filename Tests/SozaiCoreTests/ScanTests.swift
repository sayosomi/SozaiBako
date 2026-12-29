import Foundation
import SozaiCore
import Testing

@Test("入れ子の録画・作品とリンク先は素材の読み込み対象外")
func nestedRoots() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let first = try tmp.file("素材/写真/花.png")
    _ = try tmp.file("素材/録画/映像.mp4")
    _ = try tmp.file("素材/録画用エフェクト/光.mov")
    _ = try tmp.file("素材/完成/書き出し.mov")
    _ = try tmp.file("素材/完成/書き出し.drt")
    _ = try tmp.file("素材/パーツ.drt")
    _ = try tmp.file("素材/.hidden.wav")
    _ = try tmp.file("素材/README.txt")
    let base = tmp.root.appending(path: "素材")
    let takes = base.appending(path: "録画")
    try FileManager.default.createSymbolicLink(at: base.appending(path: "別名"), withDestinationURL: takes)

    var selection = LibraryFolders()
    try selection.choose(base, for: .materials)
    try selection.choose(takes, for: .footage)
    try selection.choose(base.appending(path: "完成"), for: .works)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(selection)
    let material = try await db.scan(.materials)
    #expect(material.state == .ready)
    #expect(Set(material.items.map(\.file.lastPathComponent)) == ["花.png", "光.mov", "パーツ.drt"])
    let before = try await db.assets(in: .footage)
    #expect(before.isEmpty)
    let footage = try await db.scan(.footage)
    let works = try await db.scan(.works)
    #expect(footage.items.map(\.file.lastPathComponent) == ["映像.mp4"])
    #expect(works.items.map(\.file.lastPathComponent) == ["書き出し.mov"])
    #expect(try Data(contentsOf: first) == Data("original".utf8))
}

@Test("切断、別種の項目による読取失敗、再接続、再走査でも台帳とメモを維持")
func reconnect() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let file = try tmp.file("SSD/テスト.wav")
    let disk = file.deletingLastPathComponent()
    let away = tmp.root.appending(path: "切断中")
    let db = try Catalog(locations: tmp.locations)
    var settings = LibraryFolders()
    try settings.choose(disk, for: .materials)
    try await db.save(settings)
    let first = try await db.scan(.materials)
    let id = try #require(first.items.first?.id)
    try await db.update(id: id, source: "", note: "カット候補")
    try FileManager.default.moveItem(at: disk, to: away)
    let offline = try await db.scan(.materials)
    #expect(offline.state == .unavailable)
    #expect(offline.items.map(\.note) == ["カット候補"])
    let obstacle = try tmp.file("SSD")
    let unreadable = try await db.scan(.materials)
    #expect(unreadable.state == .unreadable)
    #expect(unreadable.items.map(\.id) == [id])
    try FileManager.default.removeItem(at: obstacle)
    try FileManager.default.moveItem(at: away, to: disk)
    _ = try tmp.file("SSD/増えた.mp3")
    let restored = try await db.scan(.materials)
    let again = try await db.scan(.materials)
    #expect(restored.state == .ready)
    #expect(restored.items.count == 2)
    #expect(restored.items.first { $0.id == id }?.note == "カット候補")
    #expect(again.items == restored.items)
}

@Test("同じフォルダの二重指定と未設定での読み込みを防ぐ")
func ambiguousRoots() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    var settings = LibraryFolders()
    let empty = try await db.scan(.works)
    #expect(empty.state == .unconfigured)
    try settings.choose(tmp.root, for: .works)
    #expect(throws: FolderError.duplicateDirectory) {
        try settings.choose(tmp.root, for: .materials)
    }
}
