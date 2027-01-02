import Foundation
@testable import SozaiCore
import Testing

@Test("Finderに追加したフォルダとドロップを同じ規則でまとめ、解除後は再作成しない")
func groupFolderArrivals() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    let root = try tmp.file("materials/one.png").deletingLastPathComponent()
    _ = try tmp.file("materials/two.png")
    try folders.choose(root, for: .materials)
    try await db.save(folders)
    #expect(try await db.scan(.materials).materialGroups.isEmpty)
    _ = try tmp.file("materials/風景/10.png")
    _ = try tmp.file("materials/風景/2.jpg")
    _ = try tmp.file("materials/風景/sound.wav")
    _ = try tmp.file("materials/風景/sound.txt")
    let drop = try tmp.file("outside/音色/one.wav").deletingLastPathComponent()
    _ = try tmp.file("outside/音色/two.mp3")
    let entry = try #require(try await db.prepareIntake([drop]).first)
    #expect(try await db.accept(entry, includeCompanions: false) == .copied)
    let scan = try await db.scan(.materials)
    #expect(scan.materialGroups.count == 2)
    let images = try #require(scan.materialGroups.first { $0.title == "風景" })
    #expect(images.representative?.filename == "2.jpg")
    #expect(images.members.count == 2)
    let sounds = try #require(scan.materialGroups.first { $0.title == "音色" })
    #expect(sounds.members.count == 2 && sounds.members.allSatisfy { $0.file.deletingLastPathComponent().lastPathComponent == "音色" })
    #expect(FileManager.default.fileExists(atPath: drop.appending(path: "one.wav").path))
    _ = try tmp.file("materials/風景/3.png")
    let added = try #require(try await db.scan(.materials).materialGroups.first { $0.record.id == images.record.id })
    #expect(added.members.count == 3 && added.record.representative == images.record.representative)
    _ = try await db.editMaterialGroup(added.record, dissolve: true)
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.scan(.materials).materialGroups.map(\.record) == [sounds.record])
}

@Test("名前を付けた組の移動でID・タグ・履歴・手動選択した付属を保つ")
func groupFolderMove() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let base = ProcessInfo.processInfo.environment["SOZAI_GROUP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? tmp.root
    let root = base.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    for file in ["sky.wav", "sky.txt", "sky.lab", "sea.mp3", "sun.mp3", "keep.png"] {
        try Data(("test-" + file).utf8).write(to: root.appending(path: file))
    }
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(root, for: .materials)
    try await db.save(folders)
    let first = try await db.scan(.materials)
    let sky = try #require(first.items.first { $0.filename == "sky.wav" })
    let txt = try #require(sky.companions.first { $0.role == .txt }?.file)
    _ = try await db.setCompanion(id: sky.id, role: .txt, choice: .selected(txt))
    let workFile = try tmp.file("works/film.mov")
    let work = try await db.saveWork(video: workFile, info: WorkInfo(video: workFile))
    try await db.editUsage(work, action: .use(sky.id))
    try await db.edit([sky.id], changes: [.tags: "自然", .note: "録音"])
    let items = try await db.scan(.materials).items.filter { ["sky.wav", "sea.mp3"].contains($0.filename) }
    let plan = try await db.prepareGroupFolder(items, representative: sky.id, name: "季節")
    #expect(plan.sources.count == 4 && plan.usedInWorks == 1)
    #expect(!fm.fileExists(atPath: plan.directory.path))
    #expect(try await db.moveToGroupFolder(plan).isEmpty)
    for source in plan.sources {
        #expect(!fm.fileExists(atPath: source.path))
        #expect(try Data(contentsOf: plan.destination(source)) == Data(("test-" + source.lastPathComponent).utf8))
    }
    let reopened = try Catalog(locations: tmp.locations)
    let scan = try await reopened.scan(.materials)
    #expect(scan.items.count == first.items.count && scan.materialGroups.map(\.record) == [plan.group])
    let moved = try #require(scan.items.first { $0.id == sky.id })
    #expect(moved.tagList == ["自然"] && moved.note == "録音" && moved.appearances.first?.work == work)
    #expect(moved.companions.first { $0.role == .txt }?.choice == .selected(plan.destination(txt)))
    #expect(moved.companions.compactMap(\.file).count == 2)
    let extra = try #require(scan.items.first { $0.filename == "sun.mp3" })
    let add = try await reopened.prepareGroupFolder(scan.materialGroups[0].members + [extra], representative: sky.id,
                                                    name: plan.group.name, existing: plan.group)
    #expect(add.sources == [extra.file])
    #expect(try await reopened.moveToGroupFolder(add).isEmpty)
    #expect(try await reopened.scan(.materials).materialGroups.first?.members.count == 3)
}

@Test("移動先の競合・差し替え・不正な名前では原本と所属を変えない")
func groupFolderConflicts() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let a = try tmp.file("materials/a.png")
    _ = try tmp.file("materials/b.png")
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(a.deletingLastPathComponent(), for: .materials)
    try await db.save(folders)
    let items = try await db.scan(.materials).items
    let id = try #require(items.first?.id)
    for name in ["", ".", "..", "../escape", "/other", "bad:name", ".secret"] {
        await #expect(throws: GroupFolderError.self) { _ = try await db.prepareGroupFolder(items, representative: id, name: name) }
    }
    let first = try await db.prepareGroupFolder(items, representative: id, name: "first")
    let conflict = try tmp.file("materials/first/a.png")
    await #expect(throws: GroupFolderError.self) { _ = try await db.moveToGroupFolder(first) }
    #expect(try Data(contentsOf: conflict) == Data("original".utf8))
    let second = try await db.prepareGroupFolder(items, representative: id, name: "second")
    try Data("other".utf8).write(to: a, options: .atomic)
    await #expect(throws: GroupFolderError.self) { _ = try await db.moveToGroupFolder(second) }
    #expect(try Data(contentsOf: a) == Data("other".utf8))
    #expect(!FileManager.default.fileExists(atPath: second.directory.path))
    #expect(try await db.materialGroups().isEmpty)
}

@Test("既存の組を移す途中で台帳の更新に失敗したらこの操作のコピーだけを戻し、再試行できる")
func groupFolderRollback() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let a = try tmp.file("materials/a.png")
    _ = try tmp.file("materials/b.png")
    var folders = LibraryFolders()
    try folders.choose(a.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let items = try await db.scan(.materials).items
    _ = try await db.createMaterialGroup(members: items.map(\.id), representative: items[0].id)
    let before = try #require(try await db.materialGroups().first)
    let plan = try await db.prepareGroupFolder(items, representative: items[1].id, name: "テストグループ", existing: before)
    let control = try Database(file: tmp.locations.support.appending(path: "Library.sqlite"))
    try control.execute("""
        CREATE TRIGGER reject_move BEFORE UPDATE OF path ON assets WHEN OLD.id=\(items[1].id)
        BEGIN SELECT RAISE(ABORT, 'synthetic write failure'); END;
        """)
    await #expect(throws: CatalogError.self) { _ = try await db.moveToGroupFolder(plan) }
    #expect(!FileManager.default.fileExists(atPath: plan.directory.path))
    #expect(try await db.materialGroups() == [before])
    #expect(try await db.assets(in: .materials).map(\.file) == items.map(\.file))
    for item in items { #expect(try Data(contentsOf: item.file) == Data("original".utf8)) }
    try control.execute("DROP TRIGGER reject_move")
    #expect(try await db.moveToGroupFolder(plan).isEmpty)
    let after = try #require(try await db.scan(.materials).materialGroups.first)
    #expect(after.record.id == before.id && after.record.name == "テストグループ")
    #expect(after.record.representative == items[1].id && after.record.members == before.members)
    let rename = try await db.prepareGroupFolder(after.members, representative: items[1].id, name: "別名", existing: after.record)
    #expect(rename.directory.deletingLastPathComponent() == plan.directory.deletingLastPathComponent())
    #expect(try await db.moveToGroupFolder(rename).isEmpty)
    #expect(try await db.scan(.materials).items.allSatisfy { $0.file.deletingLastPathComponent() == rename.directory })
}
