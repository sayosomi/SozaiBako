import Foundation
@testable import SozaiCore
import Testing

@Test("選択した不在原本だけを解除し、再起動・切断後も履歴と付属を保ち、元の場所で復帰する")
func missingMaterialHistory() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let voice = try tmp.file("materials/line.wav")
    let sidecar = try tmp.file("materials/line.txt")
    let project = try tmp.file("materials/voice.vvproj")
    let other = try tmp.file("materials/other.wav")
    let root = voice.deletingLastPathComponent()
    let movie = try tmp.file("movies/story.mov")
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.addMaterials([root])
    try scope.choose(movie.deletingLastPathComponent(), for: .works)
    try await db.save(scope)
    let items = try await db.scan(.materials).items
    let line = try #require(items.first { $0.filename == "line.wav" })
    let editor = try #require(items.first { $0.media == .project })
    let second = try #require(items.first { $0.filename == "other.wav" })
    let work = try await db.saveWork(video: movie, info: WorkInfo(video: movie))
    try await db.editUsage(work, action: .use(line.id))
    try await db.changeProduction([line, second], to: .source(editor))
    try await db.edit([line.id], changes: [.tags: "話者"])
    _ = try await db.createMaterialGroup(members: [line.id, second.id], representative: line.id)
    let check = try await checkOf(db, work, .niconico)
    #expect(check.items.first?.source.asset == line.id)
    for url in [voice, project, other] { try fm.removeItem(at: url) }
    let review = try await db.missingMaterials()
    #expect(Set(review.items.map(\.id)) == [line.id, editor.id, second.id])
    let chosen = review.items.filter { $0.id != second.id }
    try await db.unregisterMissingMaterials(chosen)
    #expect(try await db.assets(in: .materials).count == 3)
    try await db.unregisterMissingMaterials(chosen, confirmed: true)
    #expect(try Data(contentsOf: sidecar) == Data("original".utf8))
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.missingMaterials().items.map(\.id) == [second.id])
    #expect(try await reopened.currentUsageLibrary(asset: line.id) == nil)
    #expect(try await checkOf(reopened, work, .niconico) == check)
    let offline = tmp.root.appending(path: "offline")
    try fm.moveItem(at: root, to: offline)
    let cached = try await reopened.scan(.materials)
    #expect(cached.state == .unavailable)
    #expect(cached.items.map(\.id) == [second.id])
    #expect(cached.items.first?.audioProjects.first?.id == editor.id)
    #expect(cached.materialGroups.first?.active.map(\.id) == [second.id])
    try fm.moveItem(at: offline, to: root)
    _ = try tmp.file("materials/line.wav")
    let restored = try await reopened.scan(.materials).items
    #expect(restored.map(\.id) == [line.id])
    #expect(restored.first?.tags == "話者")
    #expect(restored.first?.audioProjects.first?.id == editor.id)
    #expect(restored.first?.appearances.first?.work == work)
}

@Test("未接続の入れ子・除外・リンク・ゴミ箱の記録は、ほかの素材フォルダが正常でも対象外")
func missingMaterialScope() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let missing = try tmp.file("library/missing.wav")
    let nested = try tmp.file("library/disk/a.wav").deletingLastPathComponent()
    let excluded = try tmp.file("library/skip.wav")
    let linked = try tmp.file("library/link.wav")
    let parent = try tmp.file("library/dir/original.wav").deletingLastPathComponent()
    _ = try tmp.file("library/trash.png")
    _ = try tmp.file("library/present.wav")
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.addMaterials([missing.deletingLastPathComponent(), nested])
    try await db.save(scope)
    let items = try await db.scan(.materials).items
    #expect(items.count == 7)
    let trash = try #require(items.first { $0.filename == "trash.png" })
    let plan = try await db.prepareTrash([.asset(.materials, trash.id)])
    let target = trash.file.deletingLastPathComponent().deletingLastPathComponent().appending(path: "trash.png")
    let moved = try await db.executeTrash(plan, confirmed: true) { file in
        do {
            try FileManager.default.moveItem(at: file, to: target)
            return TrashMoveOutcome(destination: target, error: nil)
        } catch { return TrashMoveOutcome(destination: nil, error: error.localizedDescription) }
    }
    try #require(moved.moved.count == 1)
    scope[material: scope.materialPaths[0]].exclusions = "skip.wav"
    try await db.save(scope)
    for url in [missing, nested, excluded, linked, parent] { try fm.removeItem(at: url) }
    try fm.createSymbolicLink(at: linked, withDestinationURL: missing)
    try fm.createSymbolicLink(at: parent, withDestinationURL: missing)
    let review = try await db.missingMaterials()
    #expect(review.items.map { $0.file.lastPathComponent } == ["missing.wav"])
    #expect(review.skippedFolders == [scope.materialPaths[1]])
    #expect(try await db.trashMarkers().map(\.asset) == [trash.id])
}

@Test("確認後に1件が戻る、接続が切れる、同じ場所に別フォルダが現れる場合は選択全体を保留")
func missingMaterialStale() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let a = try tmp.file("first/a.wav")
    let b = try tmp.file("second/b.wav")
    let second = b.deletingLastPathComponent()
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.addMaterials([a.deletingLastPathComponent(), second])
    try await db.save(scope)
    _ = try await db.scan(.materials)
    for url in [a, b] { try fm.removeItem(at: url) }
    let shown = try await db.missingMaterials().items
    #expect(shown.count == 2)
    _ = try tmp.file("second/b.wav")
    await #expect(throws: MissingMaterialError.stale) { try await db.unregisterMissingMaterials(shown, confirmed: true) }
    try fm.moveItem(at: second, to: tmp.root.appending(path: "off"))
    await #expect(throws: MissingMaterialError.stale) { try await db.unregisterMissingMaterials(shown, confirmed: true) }
    try fm.createDirectory(at: second, withIntermediateDirectories: false)
    #expect(try await db.missingMaterials().items.count == 2)
    await #expect(throws: MissingMaterialError.stale) { try await db.unregisterMissingMaterials(shown, confirmed: true) }
    #expect(try await db.assets(in: .materials).count == 2)
}

@Test("原本の上位にある Volumes だけが読めても、外付けディスクが接続中とはみなさない")
func missingMaterialMount() {
    let path = "/Volumes/Sample/voices/a.wav"
    #expect(!MissingMaterial.volumeCovers(path, mount: nil))
    #expect(!MissingMaterial.volumeCovers(path, mount: "/"))
    #expect(!MissingMaterial.volumeCovers(path, mount: "/Volumes/Sam"))
    #expect(!MissingMaterial.volumeCovers(path, mount: "/Volumes/Sample 1"))
    #expect(MissingMaterial.volumeCovers(path, mount: "/Volumes/Sample"))
    #expect(MissingMaterial.volumeCovers("/Volumes/Sample", mount: "/Volumes/Sample"))
    #expect(MissingMaterial.volumeCovers("/tmp/sample.wav", mount: "/"))
}
