import Foundation
@testable import SozaiCore
import Testing

@Test("4形式の編集元と仮題を一括登録し、同じ音声の制作作品と使用した2作品を独立して保持する")
func audioProjectWorkflow() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let base = try tmp.file("projects/dialog.VPP").deletingLastPathComponent()
    for name in ["talk.vvproj", "batch.voiceger.json", "song.musicxml", "preferences.json", "capture.xml", "voiceger.json"] {
        _ = try tmp.file("projects/" + name)
    }
    let audio = try tmp.file("sounds/line.wav")
    _ = try tmp.file("sounds/line.txt")
    _ = try tmp.file("sounds/reply.wav")
    let a = try tmp.file("movies/first.mov"), b = try tmp.file("movies/second.mov")
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.addMaterials([base, audio.deletingLastPathComponent()])
    try scope.choose(a.deletingLastPathComponent(), for: .works)
    try await db.save(scope)
    let initial = try await db.scan(.materials)
    #expect(initial.items.count == 6)
    var query = LibraryQuery()
    query.expression = "type:project"
    let projects = query.results(in: initial.items)
    #expect(Set(projects.compactMap { $0.audioProjects.first?.format }) == [.voicepeak, .voicevox, .voiceger, .musicXML])
    #expect(MediaType(base.appending(path: "score.MXL")) == .project)
    try await db.changeProduction(projects, to: .draft("  海辺の記録  "))
    let draft = try await db.scan(.materials).items
    query.expression = "type:project 海辺"
    let group = query.results(in: draft)
    #expect(group.count == 4)
    let voice = try #require(group.first { $0.audioProjects.first?.format == .voicevox })
    let lines = draft.filter { $0.media == .audio }
    try await db.changeProduction(lines, to: .source(voice))
    let first = try await db.saveWork(video: a, info: WorkInfo(video: a))
    let second = try await db.saveWork(video: b, info: WorkInfo(video: b))
    let choices = try await db.productionWorks()
    let work = try #require(choices.first { $0.id == first })
    try await db.changeProduction(group, to: .work(work))
    let line = try #require(lines.first { $0.filename == "line.wav" })
    try await db.editUsage(first, action: .use(line.id))
    try await db.editUsage(second, action: .use(line.id))
    let reopened = try Catalog(locations: tmp.locations)
    let works = try await reopened.scan(.works).items
    #expect(Set(works.first { $0.id == first }?.audioProjects.map(\.id) ?? []) == Set(projects.map(\.id)))
    #expect(works.first { $0.id == second }?.audioProjects.isEmpty == true)
    let linked = try await reopened.scan(.materials).items
    query.expression = "type:audio VOICEVOX"
    let matches = query.results(in: linked)
    #expect(matches.count == 2)
    #expect(matches.allSatisfy { $0.audioProjects.first?.id == voice.id && $0.audioProjects.first?.work == work })
    let used = try #require(matches.first { $0.id == line.id })
    #expect(Set(used.appearances.map(\.work)) == [first, second])
    #expect(matches.first { $0.id != line.id }?.appearances.isEmpty == true)
    let transfer = TransferPlan(targets: [used], original: { $0.file })
    #expect(Set(transfer.files.map(\.lastPathComponent)) == ["line.wav", "line.txt"])
    let plan = try await reopened.prepareTrash([.asset(.materials, line.id)])
    #expect(Set(plan.files.map(\.lastPathComponent)) == ["line.wav", "line.txt"])
    let whole = try await reopened.prepareTrash([.work(first)])
    #expect(whole.files.map(\.lastPathComponent) == ["first.mov"])
    try await reopened.changeProduction([used], to: .source(nil))
    let removed = try await reopened.scan(.materials).items
    #expect(removed.first { $0.id == line.id }?.audioProjects.isEmpty == true)
    #expect(removed.first { $0.id == line.id }?.appearances.count == 2)
    #expect(query.results(in: removed).count == 1)
    try await reopened.changeProduction(removed.filter { $0.media == .project }, to: .clearProduction)
    #expect(try await reopened.scan(.works).items.allSatisfy { $0.audioProjects.isEmpty })
}

@Test("同名の別編集元を区別し、古い一括変更とリンク置換を拒否する")
func audioProjectSafety() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = try tmp.file("sources/a.vvproj").deletingLastPathComponent()
    let alternate = try tmp.file("sources/nested/a.vvproj")
    _ = try tmp.file("sources/one.wav")
    _ = try tmp.file("sources/two.wav")
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.addMaterials([root])
    try await db.save(scope)
    let items = try await db.scan(.materials).items
    let lines = items.filter { $0.media == .audio }
    let nested = try #require(items.first { $0.file.deletingLastPathComponent().lastPathComponent == "nested" })
    let main = try #require(items.first { $0.media == .project && $0.id != nested.id })
    try await db.changeProduction([lines[1]], to: .source(main))
    await #expect(throws: ProductionError.stale) { try await db.changeProduction(lines, to: .source(nested)) }
    let current = try await db.scan(.materials).items
    #expect(current.first { $0.id == lines[0].id }?.audioProjects.isEmpty == true)
    let one = try #require(current.first { $0.id == lines[1].id })
    #expect(one.audioProjects.first?.file == main.file)
    try await db.changeProduction([one], to: .source(nested))
    let updated = try await db.scan(.materials).items
    #expect(updated.first { $0.id == one.id }?.audioProjects.first?.id == nested.id)
    try FileManager.default.removeItem(at: alternate)
    try FileManager.default.createSymbolicLink(at: alternate, withDestinationURL: main.file)
    await #expect(throws: ProductionError.stale) { try await db.changeProduction([lines[0]], to: .source(nested)) }
    let video = try tmp.file("movie/export.mov")
    var info = WorkInfo(video: video)
    info.related = [main.file]
    let id = try await db.saveWork(video: video, info: info)
    #expect(try await db.prepareTrash([.work(id)]).files.map(\.lastPathComponent) == ["export.mov"])
}

@Test("形式11から既存の音声情報を維持して移行し、編集元と仮題を控えから復元する")
func audioProjectMigration() async throws {
    let tmp = TestStorage(), destination = TestStorage()
    defer { try? tmp.remove(); try? destination.remove() }
    let sound = try tmp.file("data/sample.wav")
    let ledger = tmp.locations.support.appending(path: "Library.sqlite")
    let audioID: Int64
    do {
        let db = try Catalog(locations: tmp.locations)
        var scope = LibraryFolders()
        try scope.addMaterials([sound.deletingLastPathComponent()])
        try await db.save(scope)
        audioID = try #require(try await db.scan(.materials).items.first?.id)
        try await db.edit([audioID], changes: [.tags: "ナレーション"])
    }
    do {
        let old = try Database(file: ledger)
        try old.execute("DROP TABLE project_productions; DROP TABLE audio_sources; PRAGMA user_version=11;")
    }
    _ = try tmp.file("data/sample.vpp")
    let db = try Catalog(locations: tmp.locations)
    let updated = try await db.scan(.materials)
    let source = try #require(updated.items.first { $0.media == .project })
    let line = try #require(updated.items.first { $0.id == audioID })
    try await db.changeProduction([line], to: .source(source))
    try await db.changeProduction([source], to: .draft("旅の記録"))
    let domain = "test." + UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: domain))
    defer { settings.removePersistentDomain(forName: domain) }
    let copy = tmp.root.appending(path: "copy", directoryHint: .isDirectory)
    try await db.backup(to: copy, preferences: PersonalSettings(settings))
    let parent = destination.locations.support.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try Catalog.restore(from: copy, into: parent)
    try Catalog.activateRestore(at: destination.locations, defaults: settings)
    let restored = try Catalog(locations: destination.locations)
    let items = try await restored.scan(.materials).items
    let restoredLine = try #require(items.first { $0.id == audioID })
    #expect(restoredLine.tagList == ["ナレーション"])
    #expect(restoredLine.audioProjects.first?.id == source.id)
    #expect(restoredLine.audioProjects.first?.draft == "旅の記録")
}

@Test("編集元にもフォルダとファイル名のタグを新規登録時と既存素材の確認後に適用する")
func audioProjectFolderTags() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = try tmp.file("out/VOICEVOX/話者A.vvproj").deletingLastPathComponent().deletingLastPathComponent()
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.addMaterials([root])
    try await db.save(scope)
    let old = try #require(try await db.scan(.materials).items.first)
    let path = try #require(scope.materialPaths.first)
    scope[material: path].commonTags = "自作"
    scope[material: path].tagFirstFolder = true
    try await db.save(scope)
    _ = try await db.saveFilenameTagRules([FilenameTagRule(pattern: "話者A", tags: ["話者A"])], replacing: .empty)
    _ = try tmp.file("out/VOICEVOX/話者A_新.vvproj")
    _ = try tmp.file("out/VOICEVOX/話者A.wav")
    let scanned = try await db.scan(.materials).items
    #expect(scanned.count == 3)
    let expected = ["自作", "VOICEVOX", "話者A"]
    #expect(scanned.first { $0.id == old.id }?.tagList == [])
    #expect(scanned.filter { $0.id != old.id }.allSatisfy { $0.tagList == expected })
    let plan = try await db.previewFilenameTags()
    #expect(plan.entries.map(\.id) == [old.id])
    #expect(plan.entries.first?.additions == expected)
    let receipt = try #require(try await db.applyFilenameTags(plan))
    #expect(try await db.scan(.materials).items.allSatisfy { $0.tagList == expected })
    try await db.undoEdit(receipt)
    #expect(try await db.scan(.materials).items.first { $0.id == old.id }?.tagList == [])
}
