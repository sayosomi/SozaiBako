import Foundation
import SQLite3
@testable import SozaiCore
import Testing

private func actual(_ file: URL) throws -> URL {
    let values = try file.resourceValues(forKeys: [.canonicalPathKey])
    return URL(fileURLWithPath: values.canonicalPath ?? file.resolvingSymlinksInPath().path, isDirectory: file.hasDirectoryPath)
}

private func substitute(_ file: URL, to folder: URL) -> TrashMoveOutcome {
    let target = folder.appending(path: UUID().uuidString + "-" + file.lastPathComponent)
    do {
        try FileManager.default.moveItem(at: file, to: target)
        return TrashMoveOutcome(destination: target, error: nil)
    } catch { return TrashMoveOutcome(destination: nil, error: error.localizedDescription) }
}

private func fixture(_ tmp: TestStorage) async throws -> (Catalog, LibraryFolders, URL) {
    let a = try tmp.file("materials/initial.png")
    let f = try tmp.file("footage/readme.txt")
    let destination = try actual(tmp.file("substitute/marker").deletingLastPathComponent())
    var folders = LibraryFolders()
    try folders.choose(a.deletingLastPathComponent(), for: .materials)
    try folders.choose(f.deletingLastPathComponent(), for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    _ = try await db.scan(.materials)
    return (db, folders, destination)
}

@Test("表示中の選択だけから確認の内訳を作り、キャンセルは変化なし。部分移動後の絞り込みと登録待ちを更新")
func materialTrashVisibleSelection() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, _, destination) = try await fixture(tmp)
    let wave = try tmp.file("materials/voice.wav")
    try writeTestSound(wave, frames: 160)
    _ = try tmp.file("materials/voice.txt")
    _ = try tmp.file("materials/voice.lab")
    _ = try tmp.file("materials/picture.png")
    _ = try tmp.file("materials/parts.drt")
    let scan = try await db.scan(.materials)
    let voice = try #require(scan.items.first { $0.file.lastPathComponent == "voice.wav" })
    let picture = try #require(scan.items.first { $0.file.lastPathComponent == "picture.png" })
    let hidden = try #require(scan.items.first { $0.file.lastPathComponent == "parts.drt" })
    var selection = AssetSelection()
    selection.setMultiple(true, in: scan.items)
    selection.selectGroup([voice, picture, hidden])
    let visible = [voice, picture]
    let request = try #require(TrashSelection(library: .materials, selection: selection, visible: visible))
    #expect(request.targets == [.asset(.materials, voice.id), .asset(.materials, picture.id)])
    #expect(TrashSelection(library: .materials, selection: selection, visible: [hidden]) != request)
    #expect(TrashSelection(library: .works, selection: selection, visible: visible) == nil)
    let plan = try await db.prepareTrash(request.targets)
    #expect(request.matchesPlan(plan))
    #expect(plan.canExecute && plan.fileCount == 4 && plan.targets.count == 2)
    #expect(plan.files.map(\.lastPathComponent) == ["voice.wav","voice.txt","voice.lab","picture.png"])
    let cancelled = try await db.executeTrashAndScan(plan, in: .materials, confirmed: false) { _ in
        Issue.record("cancel must not invoke move")
        return TrashMoveOutcome(destination: nil, error: "unexpected")
    }
    #expect(cancelled.result.outcome == .cancelled && cancelled.scan == nil)
    #expect(try await db.trashMarkers().isEmpty)
    #expect(try await db.scan(.materials).items == scan.items)
    let refresh = try await db.executeTrashAndScan(plan, in: .materials, confirmed: true) { file in
        if file == picture.file { return TrashMoveOutcome(destination: nil, error: "synthetic failure") }
        return substitute(file, to: destination)
    }
    #expect(refresh.result.outcome == .failed && refresh.result.moved.count == 3)
    #expect(refresh.result.files.last?.status == .failed(message: "synthetic failure", reportedDestination: nil))
    let after = try #require(refresh.scan)
    #expect(after.state == .ready && !after.items.contains { $0.id == voice.id })
    #expect(after.items.contains { $0.id == picture.id } && after.items.contains { $0.id == hidden.id })
    #expect(FileManager.default.fileExists(atPath: hidden.file.path))
    #expect(after.items.filter(InboxFilter.pending.matches).map(\.id).contains(voice.id) == false)
    #expect(after.items.filter(InboxFilter.pending.matches).map(\.id).contains(hidden.id))
    var q = LibraryQuery()
    q.expression = "has:txt"
    #expect(q.results(in: after.items).isEmpty)
    var counts = SidebarCounts(after.items)
    #expect(counts.count(.companion(.txt), book: SearchBook()) == 0)
    let removed = refresh.result.movedAssetIDs(in: plan)
    #expect(removed == [voice.id])
    var fallback = scan
    fallback.removeMovedBodies(refresh.result, plan: plan)
    #expect(fallback.items.map(\.id) == after.items.map(\.id))
    selection.reconcile(in: after.items.filter { $0.id == picture.id })
    #expect(selection.items(in: after.items).map(\.id) == [picture.id])
    // 登録待ちの下書きも確認済みの移動分だけ除ける。
    let draft = RegistrationSelection([voice, picture, hidden]).keeping([picture, hidden])
    #expect(draft.selected == [picture.id, hidden.id])
    #expect(draft.ids == [picture.id, hidden.id])
}

@Test("移動と切断を区別し、同名別ファイルを以前の台帳に結び付けず、同じ原本の復元で情報と履歴を保つ")
func materialTrashRestoreIdentity() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, scope, destination) = try await fixture(tmp)
    let wave = try tmp.file("materials/voice.wav")
    try writeTestSound(wave, frames: 160)
    _ = try tmp.file("materials/voice.txt")
    _ = try tmp.file("materials/voice.lab")
    let initial = try await db.scan(.materials)
    let voice = try #require(initial.items.first { $0.file.lastPathComponent == "voice.wav" })
    let remaining = try #require(initial.items.first { $0.file.lastPathComponent == "initial.png" })
    _ = try await db.toggleFavorite(id: voice.id)
    try await db.edit([voice.id], changes: [.tags: "synthetic", .note: "keep", .source: "https://example.invalid/voice", .author: "test"])
    let license = documented()
    try await db.saveLicense(license, for: .asset(voice.id), confirming: true)
    let workFile = try tmp.file("works/work.mov")
    let work = try await db.saveWork(video: workFile, info: WorkInfo(video: workFile))
    try await db.editUsage(work, action: .use(voice.id))
    let post = try await db.savePost(checkOf(db, work, .x), date: "2026-02-14", url: "https://example.invalid/work", credits: "test")
    let before = try #require(try await db.scan(.materials).items.first { $0.id == voice.id })
    let plan = try await db.prepareTrash([.asset(.materials, voice.id)])
    #expect(plan.canExecute && plan.usage.first?.work == work)
    let refresh = try await db.executeTrashAndScan(plan, in: .materials, confirmed: true) { file in
        substitute(file, to: destination)
    }
    #expect(refresh.result.outcome == .completed && refresh.result.moved.count == 3)
    #expect(try await db.trashMarkers().count == 3)
    let reopened = try Catalog(locations: tmp.locations)
    let root = URL(fileURLWithPath: try #require(scope.paths[.materials]), isDirectory: true)
    let away = destination.appending(path: "away", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: root, to: away)
    let offline = try await reopened.scan(.materials)
    #expect(offline.state == .unavailable && offline.items.map(\.id) == [remaining.id])
    #expect(try await reopened.trashMarkers().count == 3)
    try FileManager.default.moveItem(at: away, to: root)
    #expect(try await reopened.scan(.materials).items.map(\.id) == [remaining.id])
    // 同名の別データを過去の素材 ID として登録しない。
    try Data("new file".utf8).write(to: voice.file)
    let replaced = try await reopened.scan(.materials)
    #expect(replaced.trashConflicts == [voice.file])
    #expect(replaced.items.map(\.id) == [remaining.id])
    await #expect(throws: CatalogError.invalidFile) { try await reopened.register(voice.file, in: .materials) }
    #expect(try Data(contentsOf: voice.file) == Data("new file".utf8))
    try FileManager.default.removeItem(at: voice.file)
    let receipts = refresh.result.moved
    for receipt in receipts {
        try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    }
    let restored = try await reopened.scan(.materials)
    let current = try #require(restored.items.first { $0.id == voice.id })
    #expect(current.id == before.id && current.favorite && current.note == before.note && current.tags == before.tags)
    #expect(current.source == before.source && current.author == before.author)
    #expect(current.arrival == before.arrival && current.companions == before.companions)
    #expect(current.appearances.map(\.id) == before.appearances.map(\.id))
    let expectedLicense = try await db.licenses().effective(.asset(voice.id))
    #expect(try await reopened.licenses().effective(.asset(voice.id)) == expectedLicense)
    #expect(try await reopened.posts(version: work, platform: .x) == [post])
    #expect(try await reopened.trashMarkers().isEmpty)
    #expect(try await reopened.scan(.materials).items == restored.items)
}

@Test("本体だけ先に手動復元したら移動済み付属は復元待ちで保持し、別候補へ自動結合しない")
func materialTrashPartialRestore() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, _, destination) = try await fixture(tmp)
    let wave = try tmp.file("materials/voice.wav")
    try writeTestSound(wave, frames: 160)
    _ = try tmp.file("materials/voice.txt")
    _ = try tmp.file("materials/voice.lab")
    let scan = try await db.scan(.materials)
    let voice = try #require(scan.items.first { $0.file.lastPathComponent == "voice.wav" })
    let plan = try await db.prepareTrash([.asset(.materials, voice.id)])
    let refresh = try await db.executeTrashAndScan(plan, in: .materials, confirmed: true) { file in
        if file.pathExtension == "lab" { return TrashMoveOutcome(destination: nil, error: "synthetic partial failure") }
        return substitute(file, to: destination)
    }
    #expect(refresh.result.moved.count == 2 && refresh.result.outcome == .failed)
    let body = try #require(refresh.result.moved.first { $0.original.file.pathExtension == "wav" })
    let part = try #require(refresh.result.moved.first { $0.original.file.pathExtension == "txt" })
    try FileManager.default.moveItem(at: body.destination.file, to: body.original.file)
    let restoredBody = try await db.scan(.materials)
    let current = try #require(restoredBody.items.first { $0.id == voice.id })
    let txt = try #require(current.companions.first { $0.role == .txt })
    #expect(txt.choice == .automatic && txt.file == nil && txt.needsReview && txt.awaitingRestore == part.original.file)
    #expect(current.companions.first { $0.role == .lab }?.file != nil)
    #expect(try await db.trashMarkers().count == 1)
    #expect(try await db.prepareTrash([.asset(.materials, voice.id)]).canExecute == false)
    try Data("unrelated replacement".utf8).write(to: part.original.file)
    let replacement = try await db.scan(.materials)
    #expect(replacement.trashConflicts == [part.original.file])
    #expect(replacement.items.first { $0.id == voice.id }?.companions.first { $0.role == .txt }?.awaitingRestore == part.original.file)
    var q = LibraryQuery()
    q.expression = "has:txt"
    #expect(q.results(in: replacement.items).isEmpty)
    try FileManager.default.removeItem(at: part.original.file)
    try FileManager.default.moveItem(at: part.destination.file, to: part.original.file)
    let all = try await db.scan(.materials)
    #expect(all.items.first { $0.id == voice.id }?.companions == voice.companions)
    #expect(try await db.trashMarkers().isEmpty)
}

@Test("撮影映像の選択したテイク・XMLだけ移動し、NG・星・グループ・時間・履歴を復元後も維持")
func footageTrashRescan() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, scope, destination) = try await fixture(tmp)
    let root = URL(fileURLWithPath: try #require(scope.paths[.footage]), isDirectory: true)
    let a = root.appending(path: "A001.mp4"), b = root.appending(path: "A002.mp4")
    try await makeMovie(a, vertical: false)
    try await makeMovie(b, vertical: true)
    _ = try tmp.file("footage/A001M01.XML")
    let scan = try await db.scan(.footage)
    let first = try #require(scan.items.first { $0.file.lastPathComponent == "A001.mp4" })
    let second = try #require(scan.items.first { $0.file.lastPathComponent == "A002.mp4" })
    _ = try await db.toggleRejected(id: first.id)
    _ = try await db.toggleFavorite(id: first.id)
    var label = TakeLabel()
    label.name = "synthetic group"
    label.note = "test"
    try await db.updateGroup([first.id, second.id], label: label)
    try await db.update(id: first.id, source: "", note: "individual")
    let before = try await db.scan(.footage)
    let workFile = try tmp.file("works/work.mov")
    let work = try await db.saveWork(video: workFile, info: WorkInfo(video: workFile))
    try await db.editUsage(work, action: .use(first.id))
    var selected = AssetSelection()
    selected.select(first.id, in: before.items)
    let request = try #require(TrashSelection(library: .footage, selection: selected, visible: before.items))
    let plan = try await db.prepareTrash(request.targets)
    #expect(plan.canExecute && plan.fileCount == 2 && plan.usage.first?.work == work)
    let refresh = try await db.executeTrashAndScan(plan, in: .footage, confirmed: true) { substitute($0, to: destination) }
    let after = try #require(refresh.scan)
    #expect(refresh.result.outcome == .completed && after.items.map(\.id) == [second.id])
    #expect(TakeGroup.organize(after.items).flatMap(\.items).count == 1)
    #expect(TakeSummary(after.items).duration < TakeSummary(before.items).duration)
    #expect(FileManager.default.fileExists(atPath: second.file.path))
    for receipt in refresh.result.moved { try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file) }
    let restored = try await db.scan(.footage)
    let item = try #require(restored.items.first { $0.id == first.id })
    #expect(restored.items.count == 2 && item.favorite && item.take?.rejected == true)
    #expect(item.take?.label == label && item.note == "individual" && item.companions == first.companions)
    #expect(TakeSummary(restored.items) == TakeSummary(before.items))
    #expect(item.appearances.first?.id == work)
    #expect(try await db.trashMarkers().isEmpty)
}

@Test("旧台帳 v5 から移動の記録を追加しても既存の情報を保持")
func trashMarkerMigration() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let file = try tmp.file("materials/image.png")
    var id: Int64 = 0
    do {
        let db = try Catalog(locations: tmp.locations)
        var scope = LibraryFolders()
        try scope.choose(file.deletingLastPathComponent(), for: .materials)
        try await db.save(scope)
        id = try #require(try await db.scan(.materials).items.first?.id)
        try await db.update(id: id, source: "", note: "old metadata")
    }
    let ledger = tmp.locations.support.appending(path: "Library.sqlite")
    do {
        let database = try Database(file: ledger)
        try database.execute("DROP TABLE trash_markers; DROP TABLE trash_intents; PRAGMA user_version=5;")
    }
    let reopened = try Catalog(locations: tmp.locations)
    let item = try #require(try await reopened.scan(.materials).items.first)
    #expect(item.id == id && item.note == "old metadata")
    #expect(try await reopened.trashMarkers().isEmpty)
    #expect(try Database(file: ledger, readOnly: true).query("PRAGMA user_version") { sqlite3_column_int($0, 0) } == [10])
}

@Test("移動先の記録保存失敗後も確定済みの移動前記録で再走査・再起動から別原本を保護")
func trashMarkerWriteFailure() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, _, destination) = try await fixture(tmp)
    let wave = try tmp.file("materials/voice.wav")
    try writeTestSound(wave, frames: 160)
    _ = try tmp.file("materials/voice.txt")
    let before = try await db.scan(.materials)
    let voice = try #require(before.items.first { $0.file.lastPathComponent == "voice.wav" })
    let plan = try await db.prepareTrash([.asset(.materials, voice.id)])
    let ledger = tmp.locations.support.appending(path: "Library.sqlite")
    let connection = try Database(file: ledger)
    try connection.execute("""
        CREATE TRIGGER reject_marker BEFORE INSERT ON trash_markers
        BEGIN SELECT RAISE(ABORT, 'synthetic record failure'); END;
        """)
    let refresh = try await db.executeTrashAndScan(plan, in: .materials, confirmed: true) { file in
        guard file == voice.file else {
            Issue.record("remaining file must not move after marker failure")
            return TrashMoveOutcome(destination: nil, error: "unexpected")
        }
        do {
            let independent = try Database(file: ledger, readOnly: true)
            let intents = try independent.query("SELECT COUNT(*) FROM trash_intents") { sqlite3_column_int($0, 0) }
            #expect(intents == [2], "全ファイルの移動前記録が他の接続からも読める")
        } catch { Issue.record("移動前記録を確認できない") }
        let moved = substitute(file, to: destination)
        do { try Data("new occupant".utf8).write(to: file) }
        catch { Issue.record("fixture replacement failed") }
        return moved
    }
    #expect(refresh.result.outcome == .failed && refresh.result.recordingFailed)
    #expect(refresh.result.moved.count == 1 && refresh.result.moved[0].destination.matchesCurrent())
    #expect(refresh.scan?.items.allSatisfy { $0.id != voice.id } == true && refresh.refreshError != nil)
    #expect(try Data(contentsOf: voice.file) == Data("new occupant".utf8))
    var fallback = before
    fallback.removeMovedBodies(refresh.result, plan: plan)
    #expect(fallback.items.allSatisfy { $0.id != voice.id })
    #expect(FileManager.default.fileExists(atPath: voice.file.deletingPathExtension().appendingPathExtension("txt").path))
    #expect(try await db.assets(in: .materials).contains { $0.id == voice.id })
    let next = try await db.scan(.materials)
    #expect(next.items.allSatisfy { $0.id != voice.id })
    #expect(next.trashConflicts == [voice.file])
    let reopened = try Catalog(locations: tmp.locations)
    let restart = try await reopened.scan(.materials)
    #expect(restart.items.allSatisfy { $0.id != voice.id })
    #expect(restart.trashConflicts == [voice.file])
    await #expect(throws: CatalogError.invalidFile) { try await reopened.register(voice.file, in: .materials) }
    #expect(try await reopened.trashMarkers().count == 1)
    let receipt = try #require(refresh.result.moved.first)
    try FileManager.default.moveItem(at: voice.file, to: destination.appending(path: "replacement.wav"))
    try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    let restored = try await reopened.scan(.materials)
    #expect(restored.items.contains { $0.id == voice.id })
    #expect(try await reopened.trashMarkers().isEmpty)
    try connection.execute("DROP TRIGGER reject_marker")
    let retry = try await reopened.prepareTrash([.asset(.materials, voice.id)])
    #expect(retry.canExecute)
    #expect(try await reopened.executeTrash(retry, confirmed: true) { substitute($0, to: destination) }.outcome == .completed)
}

@Test("大小文字区別の実ボリュームでは別の名前の原本を移動済みと混同しない")
func caseSensitiveTrashMarker() async throws {
    guard let rootPath = ProcessInfo.processInfo.environment["SOZAI_CASE_SENSITIVE_TEST_ROOT"] else { return }
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = URL(fileURLWithPath: rootPath, isDirectory: true).appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let library = root.appending(path: "library", directoryHint: .isDirectory)
    let destination = root.appending(path: "substitute", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    let first = library.appending(path: "a.png"), second = library.appending(path: "a.PNG")
    try Data("original".utf8).write(to: first)
    try #require(!FileManager.default.fileExists(atPath: second.path))
    try Data("separate".utf8).write(to: second)
    var folders = LibraryFolders()
    try folders.choose(library, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let before = try await db.scan(.materials)
    let selected = try #require(before.items.first { $0.file.lastPathComponent == "a.png" })
    let separate = try #require(before.items.first { $0.file.lastPathComponent == "a.PNG" })
    let plan = try await db.prepareTrash([.asset(.materials, selected.id)])
    let fake = try actual(destination)
    let refresh = try await db.executeTrashAndScan(plan, in: .materials, confirmed: true) { substitute($0, to: fake) }
    #expect(refresh.result.outcome == .completed && refresh.scan?.items.map(\.id) == [separate.id])
    #expect(refresh.scan?.trashConflicts.isEmpty == true)
    let receipt = try #require(refresh.result.moved.first)
    try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    #expect(Set(try await db.scan(.materials).items.map(\.id)) == [selected.id, separate.id])
    #expect(try await db.trashMarkers().isEmpty)
}

@Test("移動前の記録保存に失敗した場合は一切のファイル操作を行わない")
func trashIntentWriteFailure() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, _, destination) = try await fixture(tmp)
    _ = try tmp.file("materials/second.png")
    let images = try await db.scan(.materials).items
    let image = try #require(images.first)
    let plan = try await db.prepareTrash(images.map { .asset(.materials, $0.id) })
    let connection = try Database(file: tmp.locations.support.appending(path: "Library.sqlite"))
    try connection.execute("CREATE TRIGGER reject_intent BEFORE INSERT ON trash_intents WHEN (SELECT COUNT(*) FROM trash_intents) > 0 BEGIN SELECT RAISE(ABORT, 'synthetic intent failure'); END")
    let result = try await db.executeTrash(plan, confirmed: true) { _ in
        Issue.record("move before durable intent")
        return TrashMoveOutcome(destination: nil, error: "unexpected")
    }
    #expect(result.outcome == .blocked && result.moved.isEmpty)
    #expect(try await db.trashMarkers().isEmpty)
    #expect(try await db.scan(.materials).items == images)
    try connection.execute("DROP TRIGGER reject_intent")
    let retry = try await db.prepareTrash([.asset(.materials, image.id)])
    #expect(retry.canExecute)
    #expect(try await db.executeTrash(retry, confirmed: true) { substitute($0, to: destination) }.outcome == .completed)
}

@Test("OS の移動結果が不明でも元の実体が確認できるまで別原本を結び付けない")
func trashUncertainMove() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, scope, destination) = try await fixture(tmp)
    let image = try #require(try await db.scan(.materials).items.first)
    let held = destination.appending(path: "unknown.png")
    let plan = try await db.prepareTrash([.asset(.materials, image.id)])
    let result = try await db.executeTrash(plan, confirmed: true) { file in
        do {
            try FileManager.default.moveItem(at: file, to: held)
            try Data("replacement".utf8).write(to: file)
        } catch { Issue.record("fixture error") }
        return TrashMoveOutcome(destination: nil, error: "synthetic no receipt")
    }
    #expect(result.outcome == .failed && result.moved.isEmpty)
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.scan(.materials).trashConflicts == [image.file])
    #expect(try await reopened.scan(.materials).items.isEmpty)
    #expect(try await reopened.trashMarkers().count == 1)
    let root = URL(fileURLWithPath: try #require(scope.paths[.materials]), isDirectory: true)
    let away = destination.appending(path: "offline", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: root, to: away)
    let offline = try await reopened.scan(.materials)
    #expect(offline.state == .unavailable && offline.items.isEmpty)
    try FileManager.default.moveItem(at: away, to: root)
    try FileManager.default.moveItem(at: image.file, to: destination.appending(path: "new.png"))
    try FileManager.default.moveItem(at: held, to: image.file)
    #expect(try await reopened.scan(.materials).items.first?.id == image.id)
    #expect(try await reopened.trashMarkers().isEmpty)
}

/// 明示的に有効化した場合だけ、自作の小さい APFS イメージでデバイス番号の変更を検証する。
@Test("同じ APFS ボリュームの再接続で元の ID を復元し、別ボリュームは拒否", .serialized, arguments: [Library.materials, .works])
func trashRemountedVolumeIdentity(_ area: Library) async throws {
    guard ProcessInfo.processInfo.environment["SOZAI_TEST_TRASH_REMOUNT"] == "1" else { return }
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try actual(tmp.file("images/seed").deletingLastPathComponent())
    let a = folder.appending(path: "A.sparseimage"), b = folder.appending(path: "B.sparseimage")
    let mount = folder.appending(path: "mount", directoryHint: .isDirectory)
    let filler = folder.appending(path: "filler", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: filler, withIntermediateDirectories: false)
    func command(_ args: [String]) throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        let errors = Pipe()
        proc.standardError = errors
        try proc.run()
        proc.waitUntilExit()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        try #require(proc.terminationStatus == 0, "\(args.first ?? ""): \(message)")
    }
    for image in [a,b] {
        try command(["create", "-size", "64m", "-fs", "APFS", "-type", "SPARSE", "-volname", UUID().uuidString, image.path])
    }
    func attach(_ image: URL, at path: URL) throws {
        try command(["attach", "-nobrowse", "-mountpoint", path.path, image.path])
    }
    func detach(_ path: URL) throws { try command(["detach", path.path]) }
    var mountAttached = false, fillerAttached = false
    defer {
        if mountAttached { try? detach(mount) }
        if fillerAttached { try? detach(filler) }
    }
    try attach(a, at: mount); mountAttached = true
    let library = mount.appending(path: "library", directoryHint: .isDirectory)
    let destination = mount.appending(path: "substitute", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    let body = library.appending(path: area == .works ? "a.mov" : "a.png")
    if area == .works {
        // AVFoundation の書き込みハンドルがマウント解除を妨げないよう、試験動画は別領域で生成してからコピー。
        let video = folder.appending(path: "template.mov")
        try await makeMovie(video, vertical: false)
        try FileManager.default.copyItem(at: video, to: body)
    }
    else { try Data("original".utf8).write(to: body) }
    var scope = LibraryFolders()
    try scope.choose(library, for: area)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    if area == .works { _ = try await db.saveWork(video: body, info: WorkInfo(video: body)) }
    let item = try #require(try await db.scan(area).items.first)
    let target: TrashTarget = area == .works ? .version(work: item.id, version: item.id) : .asset(area, item.id)
    let plan = try await db.prepareTrash([target])
    let result = try await db.executeTrash(plan, confirmed: true) { substitute($0, to: destination) }
    let receipt = try #require(result.moved.first)
    try detach(mount); mountAttached = false
    // 同じマウントパスで別ボリュームを接続しても、元 ID を再利用させない。
    try attach(b, at: mount); mountAttached = true
    try FileManager.default.createDirectory(at: library, withIntermediateDirectories: false)
    try Data("original".utf8).write(to: body)
    let wrong = try TrashFileIdentity.read(body)
    #expect(wrong.volumeUUID != receipt.original.volumeUUID)
    #expect(!receipt.original.samePersistedOriginal(as: wrong))
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.scan(area).trashConflicts == [body])
    #expect(try await reopened.scan(area).items.isEmpty)
    try detach(mount); mountAttached = false
    try attach(b, at: filler); fillerAttached = true
    try attach(a, at: mount); mountAttached = true
    let remounted = try TrashFileIdentity.read(receipt.destination.file)
    try #require(receipt.original.object.device != remounted.object.device, "実際のデバイス番号変更が必要")
    let restore = try #require(try await reopened.prepareTrashRestore())
    #expect(restore.canMove)
    let refresh = try await reopened.restoreTrashAndScan(restore, confirmed: true)
    #expect(refresh.result.outcome == .completed && refresh.result.restoredCount == 1)
    let restored = try TrashFileIdentity.read(body)
    #expect(!receipt.original.sameOriginal(as: restored))
    #expect(receipt.original.samePersistedOriginal(as: restored))
    var legacy = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt.original)) as? [String: Any])
    legacy.removeValue(forKey: "parentVolumes")
    let oldParentProof = try JSONDecoder().decode(TrashFileIdentity.self, from: JSONSerialization.data(withJSONObject: legacy))
    #expect(oldParentProof.matchesRestoredOriginal(restored))
    var oldRecord = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(receipt.original)) as? [String: Any])
    oldRecord.removeValue(forKey: "volumeUUID")
    let withoutUUID = try JSONDecoder().decode(TrashFileIdentity.self, from: JSONSerialization.data(withJSONObject: oldRecord))
    #expect(!withoutUUID.samePersistedOriginal(as: restored))
    #expect(try await reopened.scan(area).items.first?.id == item.id)
    #expect(try await reopened.trashMarkers().isEmpty)
}

@Test("撮影テイク一式の直前移動を戻し、別の撮影テイクを触らず登録と個別情報を保持")
func restoreFootageGroup() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, _, destination) = try await fixture(tmp)
    let root = tmp.root.appending(path: "footage", directoryHint: .isDirectory)
    let a = root.appending(path: "A001.mp4"), b = root.appending(path: "A002.mp4")
    try await makeMovie(a, vertical: false)
    try await makeMovie(b, vertical: true)
    _ = try tmp.file("footage/A001M01.XML")
    let before = try await db.scan(.footage)
    let item = try #require(before.items.first { $0.file.lastPathComponent == "A001.mp4" })
    let other = try #require(before.items.first { $0.file.lastPathComponent == "A002.mp4" })
    try await db.update(id: item.id, source: "", note: "individual")
    _ = try await db.toggleFavorite(id: item.id)
    _ = try await db.toggleRejected(id: item.id)
    let plan = try await db.prepareTrash([.asset(.footage,item.id)])
    let moved = try await db.executeTrashAndScan(plan, in: .footage, confirmed: true) { substitute($0, to: destination) }
    #expect(moved.result.moved.count == 2 && moved.scan?.items.map(\.id) == [other.id])
    let restore = try #require(try await db.prepareTrashRestore())
    let refresh = try await db.restoreTrashAndScan(restore, confirmed: true)
    #expect(refresh.result.outcome == .completed && refresh.result.restoredCount == 2)
    let actual = try #require(refresh.scans[.footage]?.items.first { $0.id == item.id })
    #expect(actual.favorite && actual.take?.rejected == true && actual.note == "individual")
    #expect(actual.companions == item.companions)
    #expect(refresh.scans[.footage]?.items.contains { $0.id == other.id } == true)
    #expect(try await db.trashMarkers().isEmpty)
}
