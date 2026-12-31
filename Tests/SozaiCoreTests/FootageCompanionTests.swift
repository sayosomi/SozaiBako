import CryptoKit
import Foundation
import SQLite3
@testable import SozaiCore
import Testing

private func xml(_ asset: Asset) throws -> CompanionRelation {
    try #require(asset.companions.first { $0.role == .xml })
}

@Test("撮影映像だけの同名と M01、大小文字、別階層・別管理区分・対象外を区別し、XML を独立登録しない")
func footageCompanionInventory() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = tmp.root.appending(path: "assets")
    let footage = root.appending(path: "footage")
    for name in ["A001.MP4", "A002.mp4", "A003.mp4", "A004.mp4", "scene.01.mp4", "A007.mov", "A008.mp4"] {
        _ = try tmp.file("assets/footage/" + name)
    }
    let matched = try tmp.file("assets/footage/A001M01.XML")
    _ = try tmp.file("assets/footage/A002.xMl")
    _ = try tmp.file("assets/footage/A003.XML")
    _ = try tmp.file("assets/footage/A003M01.xml")
    _ = try tmp.file("assets/footage/A004-more.xml")
    _ = try tmp.file("assets/footage/A004m01.xml")
    _ = try tmp.file("assets/footage/other/A004.XML")
    _ = try tmp.file("assets/footage/scene.01M01.xml")
    _ = try tmp.file("assets/footage/scene.xml")
    _ = try tmp.file("assets/footage/A007.XML") // MOV is not an MP4 body.
    _ = try tmp.file("assets/footage/.hidden.mp4")
    _ = try tmp.file("assets/footage/.hidden.xml")
    _ = try tmp.file("assets/footage/Camera.app/Contents/P01.mp4")
    _ = try tmp.file("assets/footage/Camera.app/Contents/P01.xml")
    _ = try tmp.file("assets/footage/works/A008.XML")
    _ = try tmp.file("assets/footage/works/finish.mp4")
    _ = try tmp.file("assets/footage/works/finish.xml")
    _ = try tmp.file("assets/footage/works/finish.drt")
    _ = try tmp.file("assets/audio.wav")
    _ = try tmp.file("assets/audio.xml")
    _ = try tmp.file("assets/A008.XML")
    _ = try tmp.file("assets/footage/management.xml")
    try FileManager.default.createSymbolicLink(at: footage.appending(path: "A008M01.xml"), withDestinationURL: matched)
    var scope = LibraryFolders()
    try scope.choose(root, for: .materials)
    try scope.choose(footage, for: .footage)
    try scope.choose(footage.appending(path: "works"), for: .works)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let material = try await db.scan(.materials)
    #expect(material.items.map(\.file.lastPathComponent) == ["audio.wav"])
    #expect(material.items.first?.companions.map(\.role) == [.txt, .lab])
    #expect(try await db.assets(in: .footage).isEmpty)
    #expect(try await db.takeRecords().isEmpty)
    let scan = try await db.scan(.footage, analyzeFootage: false)
    #expect(scan.state == .ready)
    #expect(scan.items.count == 7)
    #expect(try await db.takeRecords().isEmpty)
    func item(_ name: String) throws -> Asset { try #require(scan.items.first { $0.file.lastPathComponent == name }) }
    #expect(try xml(item("A001.MP4")).file?.lastPathComponent == "A001M01.XML")
    #expect(try xml(item("A002.mp4")).file?.lastPathComponent == "A002.xMl")
    #expect(try xml(item("A003.mp4")).needsReview)
    #expect(try xml(item("A003.mp4")).file == nil)
    #expect(try xml(item("A004.mp4")).file == nil)
    #expect(try xml(item("A004.mp4")).candidates.isEmpty)
    #expect(try xml(item("scene.01.mp4")).file?.lastPathComponent == "scene.01M01.xml")
    #expect(try item("A007.mov").companions.isEmpty)
    #expect(try xml(item("A008.mp4")).candidates.isEmpty)
    #expect(try await db.assets(in: .footage).count == 7)
    #expect(try await db.assets(in: .works).isEmpty)
    let works = try await db.scan(.works)
    #expect(works.items.map(\.file.lastPathComponent) == ["finish.mp4"])
    #expect(works.items.first?.companions.isEmpty == true)
    #expect(try Data(contentsOf: matched) == Data("original".utf8))
}

@Test("XML の二形式と共有候補を決め打ちせず、明示指定と解除は一件だけに効く")
func sharedFootageCompanion() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let original = try tmp.file("footage/A001.MP4")
    _ = try tmp.file("footage/A003.mp4")
    _ = try tmp.file("footage/A003.xml")
    _ = try tmp.file("footage/A003M01.XML")
    let firstXML = try tmp.file("footage/A001M01.XML")
    var scope = LibraryFolders()
    try scope.choose(original.deletingLastPathComponent(), for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let first = try await db.scan(.footage, analyzeFootage: false)
    let a = try #require(first.items.first { $0.file.lastPathComponent == "A001.MP4" })
    let three = try #require(first.items.first { $0.file.lastPathComponent == "A003.mp4" })
    #expect(try xml(a).file?.lastPathComponent == firstXML.lastPathComponent)
    #expect(try xml(three).needsReview)
    // 走査前の新しい本体でも最新の相互候補を検証する。
    _ = try tmp.file("footage/A001M01.MP4")
    #expect(try await db.currentCompanion(for: a, role: .xml) == nil)
    let both = try await db.scan(.footage, analyzeFootage: false)
    let firstTake = try #require(both.items.first { $0.id == a.id })
    let secondTake = try #require(both.items.first { $0.file.lastPathComponent == "A001M01.MP4" })
    #expect(try xml(firstTake).file == nil && xml(firstTake).needsReview)
    #expect(try xml(secondTake).file == nil && xml(secondTake).needsReview)
    let shared = try #require(try xml(firstTake).candidates.first)
    let chose = try await db.setCompanion(id: firstTake.id, in: .footage, role: .xml, choice: .selected(shared))
    #expect(try xml(try #require(chose.items.first { $0.id == firstTake.id })).file == shared)
    #expect(try xml(try #require(chose.items.first { $0.id == secondTake.id })).file == nil)
    await #expect(throws: CompanionError.alreadyAssigned) {
        try await db.setCompanion(id: secondTake.id, in: .footage, role: .xml, choice: .selected(shared))
    }
    let left = try await db.setCompanion(id: firstTake.id, in: .footage, role: .xml, choice: .excluded)
    #expect(try xml(try #require(left.items.first { $0.id == firstTake.id })).file == nil)
    #expect(try xml(try #require(left.items.first { $0.id == secondTake.id })).file == shared)
    let one = try #require(try xml(three).candidates.first { $0.lastPathComponent == "A003M01.XML" })
    let fixed = try await db.setCompanion(id: three.id, in: .footage, role: .xml, choice: .selected(one))
    #expect(try xml(try #require(fixed.items.first { $0.id == three.id })).file == one)
    await #expect(throws: CompanionError.invalidSelection) {
        try await db.setCompanion(id: three.id, in: .footage, role: .xml, choice: .selected(shared))
    }
    await #expect(throws: CompanionError.invalidSelection) {
        try await db.setCompanion(id: three.id, in: .footage, role: .txt, choice: .automatic)
    }
    #expect(try Data(contentsOf: firstXML) == Data("original".utf8))
}

@Test("自作 MP4 の XML 追加・差し替え・消失・再起動・再接続後も時間、グループと履歴を保つ")
func footageCompanionLifecycle() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = tmp.root.appending(path: "footage")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let a = folder.appending(path: "sample.MP4"), b = folder.appending(path: "second.mp4")
    try await makeMovie(a, vertical: false)
    try await makeMovie(b, vertical: true)
    var scope = LibraryFolders()
    try scope.choose(folder, for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let first = try await db.scan(.footage)
    #expect(TakeSummary(first.items).count == 2)
    #expect(TakeSummary(first.items).duration == 0.5)
    let item = try #require(first.items.first { $0.file.lastPathComponent == "sample.MP4" })
    var label = TakeLabel()
    label.name = "グループ"
    label.note = "共通"
    try await db.updateGroup([item.id], label: label)
    try await db.update(id: item.id, source: "", note: "個別")
    _ = try await db.toggleFavorite(id: item.id)
    _ = try await db.toggleRejected(id: item.id)
    let video = try tmp.file("completed.mov")
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    try await db.editUsage(work, action: .use(item.id))
    let before = try #require(try await db.scan(.footage).items.first { $0.id == item.id })
    let xmlFile = try tmp.file("footage/sampleM01.XML")
    let initial = try await db.scan(.footage)
    let added = try #require(initial.items.first { $0.id == item.id })
    #expect(added.take == before.take && added.note == before.note && added.favorite)
    #expect(added.appearances.map(\.work) == [work])
    #expect(TakeSummary(initial.items) == TakeSummary(first.items))
    #expect(try xml(added).file?.lastPathComponent == xmlFile.lastPathComponent)
    let candidate = try #require(try xml(added).file)
    _ = try await db.setCompanion(id: item.id, in: .footage, role: .xml, choice: .excluded)
    let reloaded = try Catalog(locations: tmp.locations)
    let excluded = try #require(try await reloaded.scan(.footage).items.first { $0.id == item.id })
    #expect(try xml(excluded).choice == .excluded && xml(excluded).file == nil)
    #expect(try Data(contentsOf: xmlFile) == Data("original".utf8))
    _ = try await reloaded.setCompanion(id: item.id, in: .footage, role: .xml, choice: .selected(candidate))
    try Data("<replacement/>".utf8).write(to: xmlFile, options: .atomic)
    let replaced = try #require(try await reloaded.scan(.footage).items.first { $0.id == item.id })
    #expect(try xml(replaced).file == candidate)
    #expect(replaced.take == before.take && replaced.appearances == before.appearances)
    try FileManager.default.removeItem(at: xmlFile)
    let missing = try #require(try await reloaded.scan(.footage).items.first { $0.id == item.id })
    #expect(try xml(missing).file == nil && xml(missing).needsReview)
    #expect(try xml(missing).choice == .selected(candidate))
    let away = tmp.root.appending(path: "away")
    try FileManager.default.moveItem(at: folder, to: away)
    let offline = try await reloaded.scan(.footage)
    #expect(offline.state == .unavailable)
    #expect(offline.items.first { $0.id == item.id }?.companions == missing.companions)
    try FileManager.default.createSymbolicLink(at: folder, withDestinationURL: away)
    let linkedRoot = try await reloaded.scan(.footage)
    #expect(linkedRoot.state == .unreadable)
    #expect(linkedRoot.items.first { $0.id == item.id }?.companions == missing.companions)
    try FileManager.default.removeItem(at: folder)
    let obstruction = try tmp.file("footage")
    let unreadable = try await reloaded.scan(.footage)
    #expect(unreadable.state == .unreadable)
    #expect(unreadable.items.first { $0.id == item.id }?.companions == missing.companions)
    await #expect(throws: CompanionError.unavailable) {
        try await reloaded.setCompanion(id: item.id, in: .footage, role: .xml, choice: .automatic)
    }
    try FileManager.default.removeItem(at: obstruction)
    try FileManager.default.moveItem(at: away, to: folder)
    _ = try tmp.file("footage/sampleM01.XML")
    let final = try await reloaded.scan(.footage)
    let restored = try #require(final.items.first { $0.id == item.id })
    #expect(try xml(restored).file == candidate)
    #expect(restored.take == before.take && restored.note == before.note && restored.favorite)
    #expect(restored.appearances.map(\.work) == [work])
    #expect(TakeSummary(final.items) == TakeSummary(first.items))
    #expect(TakeGroup.organize(final.items).first { $0.items.contains { $0.id == item.id } }?.label == label)
}

@Test("形式4の音声の解除を共通付属台帳へ移行し、旧・新バックアップ復元で判断を保持する")
func footageCompanionMigration() async throws {
    let a = TestStorage(), b = TestStorage(), c = TestStorage()
    let fm = FileManager.default
    let domain = "test." + UUID().uuidString
    let settings = try #require(UserDefaults(suiteName: domain))
    defer {
        try? a.remove(); try? b.remove(); try? c.remove()
        settings.removePersistentDomain(forName: domain)
    }
    let wav = try a.file("assets/voice.wav")
    _ = try a.file("assets/voice.txt")
    let mp4 = try a.file("footage/take.mp4")
    _ = try a.file("footage/takeM01.xml")
    var scope = LibraryFolders()
    try scope.choose(wav.deletingLastPathComponent(), for: .materials)
    try scope.choose(mp4.deletingLastPathComponent(), for: .footage)
    let backup = a.root.appending(path: "old-backup")
    let id: Int64
    do {
        let original = try Catalog(locations: a.locations)
        try await original.save(scope)
        id = try #require(try await original.scan(.materials).items.first?.id)
        _ = try await original.setCompanion(id: id, role: .txt, choice: .excluded)
        try await original.backup(to: backup, preferences: PersonalSettings(settings))
    }
    let ledger = a.locations.support.appending(path: "Library.sqlite")
    for file in [ledger, backup.appending(path: "Library.sqlite")] {
        let database = try Database(file: file)
        try database.execute("ALTER TABLE companions RENAME TO audio_companions; PRAGMA user_version=4;")
    }
    struct Manifest: Codable {
        let format: Int
        let hashes: [Data]
    }
    let hashes = try ["Library.sqlite", "Folders.json", "Settings.json"].map {
        Data(SHA256.hash(data: try Data(contentsOf: backup.appending(path: $0))))
    }
    try JSONEncoder().encode(Manifest(format: 1, hashes: hashes)).write(to: backup.appending(path: "Backup.json"))
    let migrated = try Catalog(locations: a.locations)
    let preserved = try #require(try await migrated.scan(.materials).items.first)
    #expect(preserved.id == id)
    #expect(preserved.companions.first { $0.role == .txt }?.choice == .excluded)
    #expect(try Database(file: ledger, readOnly: true).query("PRAGMA user_version") { sqlite3_column_int($0, 0) } == [13])
    let restoredParent = b.locations.support.deletingLastPathComponent()
    try fm.createDirectory(at: restoredParent, withIntermediateDirectories: true)
    try Catalog.restore(from: backup, into: restoredParent)
    try Catalog.activateRestore(at: b.locations, defaults: settings)
    let restored = try Catalog(locations: b.locations)
    #expect(try await restored.scan(.materials).items.first?.companions.first { $0.role == .txt }?.choice == .excluded)
    let take = try #require(try await restored.scan(.footage, analyzeFootage: false).items.first)
    #expect(try xml(take).file != nil)
    _ = try await restored.setCompanion(id: take.id, in: .footage, role: .xml, choice: .excluded)
    let newBackup = b.root.appending(path: "new-backup")
    try await restored.backup(to: newBackup, preferences: PersonalSettings(settings))
    let newParent = c.locations.support.deletingLastPathComponent()
    try fm.createDirectory(at: newParent, withIntermediateDirectories: true)
    try Catalog.restore(from: newBackup, into: newParent)
    try Catalog.activateRestore(at: c.locations, defaults: settings)
    let recovered = try Catalog(locations: c.locations)
    let recoveredTake = try #require(try await recovered.scan(.footage, analyzeFootage: false).items.first)
    #expect(recoveredTake.id == take.id)
    #expect(try xml(recoveredTake).choice == .excluded)
    #expect(try xml(recoveredTake).file == nil)
    #expect(try await recovered.scan(.materials).items.first?.companions.first { $0.role == .txt }?.choice == .excluded)
}

@Test("素材・撮影フォルダの祖先がリンクに置換されたら既存の項目と関連を保ち、復帰後に元の組を扱う",
      arguments: [Library.footage, .materials])
func footageAncestorLink(_ library: Library) async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let role: CompanionRole = library == .footage ? .xml : .txt
    let bodyExtension = library == .footage ? "MP4" : "WAV"
    let body = try tmp.file("parent/footage/A001." + bodyExtension)
    let companion = try tmp.file("parent/footage/A001." + role.label)
    let a = body.deletingLastPathComponent()
    let parent = a.deletingLastPathComponent()
    let away = tmp.root.appending(path: "away", directoryHint: .isDirectory)
    let substitute = try tmp.file("unrelated/footage/different." + bodyExtension)
    _ = try tmp.file("unrelated/footage/different." + role.label)
    var scope = LibraryFolders()
    try scope.choose(a, for: library)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let initial = try await db.scan(library, analyzeFootage: false)
    let shown = try #require(initial.items.first)
    #expect(initial.state == .ready && initial.items.count == 1)
    #expect(shown.companions.first { $0.role == role }?.file?.lastPathComponent == companion.lastPathComponent)
    try FileManager.default.moveItem(at: parent, to: away)
    try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: substitute.deletingLastPathComponent().deletingLastPathComponent())

    let linked = try await db.scan(library, analyzeFootage: false)
    #expect(linked.state == .unreadable)
    #expect(linked.items.map(\.id) == [shown.id])
    #expect(linked.items.first?.companions == shown.companions)
    #expect(try await db.assets(in: library).map(\.id) == [shown.id])
    await #expect(throws: CompanionError.unavailable) {
        try await db.setCompanion(id: shown.id, in: library, role: role, choice: .excluded)
    }
    #expect(try await db.currentCompanion(for: shown, role: role) == nil)
    try FileManager.default.removeItem(at: parent)
    try FileManager.default.moveItem(at: away, to: parent)
    let restored = try await db.scan(library, analyzeFootage: false)
    #expect(restored.state == .ready)
    #expect(restored.items == initial.items)
    #expect(try await db.currentCompanion(for: shown, role: role) == shown.companions.first { $0.role == role }?.file)
    #expect(try Data(contentsOf: companion) == Data("original".utf8))
    #expect(try Data(contentsOf: substitute) == Data("original".utf8))
}
