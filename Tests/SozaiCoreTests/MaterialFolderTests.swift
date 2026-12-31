import Foundation
@testable import SozaiCore
import Testing

@Test("従来の設定に複数の場所を追加し、入れ子は最深の設定で一度だけ読む")
func multipleMaterialLocations() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let parent = try tmp.file("shared/same.wav").deletingLastPathComponent()
    let child = try tmp.file("shared/pack/same.wav").deletingLastPathComponent()
    let other = try tmp.file("elsewhere/same.wav").deletingLastPathComponent()
    let camera = try tmp.file("shared/pack/shoot/movie.mov").deletingLastPathComponent()
    _ = try tmp.file("shared/pack/photo.png")
    _ = try tmp.file("shared/pack/backup/temp.wav")
    _ = try tmp.file("shared/pack/movie.mov")
    _ = try tmp.file("shared/pack/tmp.mp3")
    let legacy = try JSONEncoder().encode(["paths": [Library.materials: try actualPath(parent)]])
    var scope = try JSONDecoder().decode(LibraryFolders.self, from: legacy)
    try scope.choose(camera, for: .footage)
    #expect(throws: FolderError.duplicateDirectory) { try scope.addMaterials([child, parent]) }
    #expect(scope.materialPaths.count == 1)
    try scope.addMaterials([other, child])
    #expect(throws: FolderError.duplicateDirectory) { try scope.choose(child, for: .works) }
    let path = try actualPath(child)
    scope[material: path].name = "配布セット"
    scope[material: path].extensions = ".WAV png mp3"
    scope[material: path].exclusions = "Backup *.MP3"
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let saved = try await db.folders()
    #expect(saved == scope)
    #expect(saved.displayName(for: path) == "配布セット")
    let items = try await db.scan(.materials).items
    #expect(items.count == 4)
    #expect(Set(items.map(\.id)).count == 4)
    #expect(try await db.scan(.footage, analyzeFootage: false).items.map(\.filename) == ["movie.mov"])
    var query = LibraryQuery()
    query.materialFolder = path
    #expect(Set(query.results(in: items).map(\.filename)) == ["same.wav", "photo.png"])
    query.type = .audio
    var book = SearchBook()
    let id = try book.save(query, name: "配布音声", in: .materials)
    let decoded = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    let found = try #require(decoded.entry(id)?.query)
    #expect(found == query)
    query.materialFolder = nil
    #expect(query != found && query.results(in: items).count == 3)
    _ = try tmp.file("shared/pack/new.wav")
    #expect(Set(try await found.results(in: db.scan(.materials).items).map(\.filename)) == ["same.wav", "new.wav"])
}

@Test("場所のルールとファイル名の共通ルールを合成し、既存分は確認後だけ追加・取消")
func materialLocationTags() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let base = try tmp.file("out/old.wav").deletingLastPathComponent()
    let second = try tmp.file("field/old.png").deletingLastPathComponent()
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.addMaterials([base, second])
    try await db.save(scope)
    let old = try await db.scan(.materials).items
    let first = try #require(old.first { $0.filename == "old.wav" })
    try await db.edit([first.id], changes: [.tags: "既存"])
    let path = try actualPath(base), field = try actualPath(second)
    scope[material: path].commonTags = "自作"
    scope[material: path].tagFirstFolder = true
    scope[material: field].useFilenameRules = false
    try await db.save(scope)
    let plan = try await db.previewFilenameTags()
    #expect(plan.entries.map(\.additions) == [["自作"]])
    let receipt = try await db.applyFilenameTags(plan)
    try await db.undoEdit(#require(receipt))
    _ = try await db.saveFilenameTagRules([FilenameTagRule(pattern: "話者A", tags: ["話者A", "tool x", "自作"])], replacing: .empty)
    _ = try tmp.file("out/Tool X/segment/話者A.wav")
    _ = try tmp.file("out/Tool X/segment/話者A.txt")
    _ = try tmp.file("out/Tool Y/話者A.wav")
    _ = try tmp.file("field/話者A.wav")
    let list = try await db.scan(.materials).items
    #expect(list.count == 5)
    #expect(list.first { $0.id == first.id }?.tagList == ["既存"])
    #expect(list.first { $0.file.path.contains("/Tool X/") }?.tagList == ["自作", "Tool X", "話者A"])
    #expect(list.first { $0.file.path.contains("/Tool Y/") }?.tagList == ["自作", "Tool Y", "話者A", "tool x"])
    #expect(list.filter { $0.materialFolder == field }.allSatisfy { $0.tagList.isEmpty })
    let preview = try await db.previewFilenameTags()
    #expect(preview.entries.map(\.id) == [first.id])
    scope[material: path].commonTags = "改訂"
    try await db.save(scope)
    await #expect(throws: FilenameTagError.stale) { try await db.applyFilenameTags(preview) }
}

@Test("コピー先とは別の場所でも新着を登録し、一部未接続でも同名音声の付属・作品履歴を混ぜない")
func materialLocationLifecycle() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try tmp.file("one/sound.wav"), b = try tmp.file("two/sound.wav")
    let dirA = a.deletingLastPathComponent(), dirB = b.deletingLastPathComponent()
    let firstPath = try actualPath(dirA), secondPath = try actualPath(dirB)
    let txt = try tmp.file("two/sound.txt")
    let workA = try tmp.file("finished/a.mov"), workB = try tmp.file("finished/b.mov")
    var scope = LibraryFolders()
    try scope.addMaterials([dirA, dirB])
    try scope.choose(workA.deletingLastPathComponent(), for: .works)
    try await db.save(scope)
    let initial = try await db.scan(.materials)
    let sound = try #require(initial.items.first { $0.materialFolder == secondPath })
    #expect(sound.companions.compactMap(\.file).map(\.path) == [try actualPath(txt)])
    #expect(initial.items.first { $0.materialFolder == firstPath }?.companions.compactMap(\.file).isEmpty == true)
    #expect(try await db.accept(b) == .existing)
    let first = try await db.saveWork(video: workA, info: WorkInfo(video: workA))
    let second = try await db.saveWork(video: workB, info: WorkInfo(video: workB))
    try await db.editUsage(first, action: .use(sound.id))
    try await db.editUsage(second, action: .use(sound.id))
    let outside = try tmp.file("elsewhere/added.png")
    scope.setDestination(secondPath)
    try await db.save(scope)
    #expect(try await db.accept(outside) == .copied)
    #expect(FileManager.default.fileExists(atPath: dirB.appending(path: "added.png").path))
    #expect(!FileManager.default.fileExists(atPath: dirA.appending(path: "added.png").path))
    _ = try tmp.file("one/new.png")
    let arrivals = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    #expect(Set(arrivals.map(\.filename)) == ["new.png", "added.png"])
    var form = Registration()
    form.fields[.note] = "新着"
    _ = try await db.registerBatch(form, items: arrivals)
    let registered = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    #expect(registered.count == 2 && registered.allSatisfy { $0.arrival?.notify == false })
    let disconnected = tmp.root.appending(path: "offline")
    try FileManager.default.moveItem(at: dirB, to: disconnected)
    _ = try tmp.file("one/live.jpg")
    let partial = try await db.scan(.materials)
    #expect(partial.state == .ready && partial.materialStates[firstPath] == .ready)
    #expect(partial.materialStates[secondPath] == .unavailable)
    let cached = try #require(partial.items.first { $0.id == sound.id })
    #expect(!partial.isReady(cached) && !cached.companionInventoryReady)
    #expect(Set(cached.appearances.map(\.work)) == [first, second])
    #expect(Set(partial.items.filter(partial.isReady).map(\.filename)) == ["sound.wav", "new.png", "live.jpg"])
    #expect(try await db.accept(a) == .existing)
    try FileManager.default.moveItem(at: disconnected, to: dirB)
    scope.removeMaterial(secondPath)
    try await db.save(scope)
    #expect(try await db.scan(.materials).items.allSatisfy { $0.materialFolder == firstPath })
    #expect(try String(contentsOf: b, encoding: .utf8) == "original")
    try scope.addMaterials([dirB])
    try await db.save(scope)
    let back = try await db.scan(.materials)
    #expect(back.items.filter { $0.note == "新着" }.count == 2)
    #expect(back.items.first { $0.id == sound.id }?.appearances.count == 2)
    #expect(back.items.allSatisfy(back.isReady))
}

@Test("除外や登録解除でグループから隠しても、原本と設定を戻すと同じ代表になる")
func materialLocationGroupScope() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let file = try tmp.file("first/cover.png"), other = try tmp.file("second/b.png")
    let root = file.deletingLastPathComponent(), path = try actualPath(root)
    var scope = LibraryFolders()
    try scope.addMaterials([root, other.deletingLastPathComponent()])
    try await db.save(scope)
    let initial = try await db.scan(.materials)
    let cover = try #require(initial.items.first { $0.filename == "cover.png" })
    _ = try await db.createMaterialGroup(members: initial.items.map(\.id), representative: cover.id)
    scope[material: path].exclusions = "cover.png"
    try await db.save(scope)
    let filtered = try await db.scan(.materials)
    let projection = MaterialGroupProjection(items: filtered.items, groups: filtered.materialGroups, query: LibraryQuery())
    #expect(projection.rows.map(\.filename) == ["b.png"])
    let claims = projection.claims(for: projection.rows)
    try await db.setMaterialFavorites(projection.rows, value: true, materialGroupClaims: claims)
    scope.removeMaterial(path)
    try await db.save(scope)
    #expect(try await db.scan(.materials).materialGroups.first?.active.map(\.filename) == ["b.png"])
    try scope.addMaterials([root])
    try await db.save(scope)
    await #expect(throws: MaterialGroupError.stale) { try await db.verifyMaterialGroupClaims(claims) }
    let restored = try await db.scan(.materials)
    #expect(restored.materialGroups.first?.representative?.id == cover.id)
    #expect(restored.items.filter(\.favorite).map(\.filename) == ["b.png"])
}

@Test("対象外の未登録音声も作品共通ファイルと付属の共有確認では保護する")
func materialLocationExcludedTrashSafety() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let video = try tmp.file("finished/item.mov")
    let body = try tmp.file("mixed/sample.wav")
    let text = try tmp.file("mixed/sample.txt")
    let extra = try tmp.file("mixed/other.wav")
    let root = body.deletingLastPathComponent()
    var scope = LibraryFolders()
    try scope.addMaterials([root])
    scope[material: try actualPath(root)].extensions = "png"
    try scope.choose(video.deletingLastPathComponent(), for: .works)
    try await db.save(scope)
    #expect(try await db.scan(.materials).items.isEmpty)
    var info = WorkInfo(video: video)
    let shared = try [text, extra].map { URL(fileURLWithPath: try actualPath($0)) }
    info.related = shared
    let work = try await db.saveWork(video: video, info: info)
    let plan = try await db.prepareTrash([.work(work)])
    #expect(!plan.canExecute)
    #expect(Set(plan.sharing.filter(\.includesUnselected).map(\.file)) == Set(shared))
    let nearby = TrashNeighborhood.read(shared[0], area: .materials, folders: scope)
    #expect(try nearby?.members.contains(actualPath(body)) == true)
}
