import Darwin
import Foundation
import SQLite3
@testable import SozaiCore
import Testing

private func canonicalRestore(_ file: URL) throws -> URL {
    let values = try file.resourceValues(forKeys: [.canonicalPathKey])
    return URL(fileURLWithPath: values.canonicalPath ?? file.resolvingSymlinksInPath().path, isDirectory: file.hasDirectoryPath)
}

private func moveToTestDestination(_ file: URL, folder: URL) -> TrashMoveOutcome {
    let destination = folder.appending(path: UUID().uuidString + "-" + file.lastPathComponent)
    do {
        try FileManager.default.moveItem(at: file, to: destination)
        return TrashMoveOutcome(destination: destination, error: nil)
    } catch { return TrashMoveOutcome(destination: nil, error: error.localizedDescription) }
}

private func restoreFixture(_ tmp: TestStorage, names: [String]) async throws -> (Catalog, [Asset], URL, LibraryFolders) {
    for name in names { _ = try tmp.file("materials/" + name) }
    let root = try canonicalRestore(tmp.root.appending(path: "materials", directoryHint: .isDirectory))
    let destination = try canonicalRestore(tmp.file("substitute/seed").deletingLastPathComponent())
    var folders = LibraryFolders()
    try folders.choose(root, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let items = try await db.scan(.materials).items
    return (db, items, destination, folders)
}

private func noRestore(_ move: TrashRestoreMove) -> String? {
    Issue.record("保留中に復元処理が呼ばれた")
    return "unexpected"
}

@Test("直前の実移動だけを復元し、キャンセル・全件失敗は前のバッチを保つ")
func restoreLatestActualBatch() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["old.png","a.png","b.png","c.png"])
    let old = try #require(items.first { $0.file.lastPathComponent == "old.png" })
    let a = try #require(items.first { $0.file.lastPathComponent == "a.png" })
    let b = try #require(items.first { $0.file.lastPathComponent == "b.png" })
    let c = try #require(items.first { $0.file.lastPathComponent == "c.png" })
    #expect(try await db.prepareTrashRestore() == nil)
    let first = try await db.prepareTrash([.asset(.materials, old.id)])
    let oldMove = try await db.executeTrash(first, confirmed: true) { moveToTestDestination($0, folder: folder) }
    let oldBatch = try #require(try await db.lastTrashRestoreBatch())
    #expect(oldBatch.entries.map(\.receipt) == oldMove.moved)
    let next = try await db.prepareTrash([.asset(.materials,a.id),.asset(.materials,b.id),.asset(.materials,c.id)])
    let cancel = try await db.executeTrash(next, confirmed: false) { _ in
        Issue.record("cancel moved file"); return TrashMoveOutcome(destination: nil, error: nil)
    }
    #expect(cancel.outcome == .cancelled)
    #expect(try await db.lastTrashRestoreBatch() == oldBatch)
    let failure = try await db.executeTrash(next, confirmed: true) { _ in TrashMoveOutcome(destination: nil, error: "synthetic") }
    #expect(failure.moved.isEmpty)
    #expect(try await db.lastTrashRestoreBatch() == oldBatch)
    _ = try await db.scan(.materials)
    let refreshed = try await db.prepareTrash([.asset(.materials,a.id),.asset(.materials,b.id),.asset(.materials,c.id)])
    let actual = try await db.executeTrash(refreshed, confirmed: true) { file in
        if file == c.file { return TrashMoveOutcome(destination: nil, error: "synthetic") }
        return moveToTestDestination(file, folder: folder)
    }
    #expect(actual.moved.count == 2)
    let reopened = try Catalog(locations: tmp.locations)
    let batch = try #require(try await reopened.lastTrashRestoreBatch())
    #expect(batch.entries.map(\.receipt) == actual.moved)
    let plan = try #require(try await reopened.prepareTrashRestore())
    #expect(plan.canMove && plan.items.map(\.availability) == [.ready,.ready])
    let cancelledRestore = try await reopened.executeTrashRestore(plan, confirmed: false, move: noRestore)
    #expect(cancelledRestore.outcome == .cancelled)
    #expect(try await reopened.lastTrashRestoreBatch() == batch)
    // 実際の上書き禁止 rename は隔離した自作原本のみに使用。macOS のゴミ箱は使わない。
    let result = try await reopened.restoreTrashAndScan(plan, confirmed: true)
    #expect(result.result.outcome == .completed && result.result.restoredCount == 2)
    #expect(Set(result.scans[.materials]?.items.map(\.id) ?? []) == [a.id,b.id,c.id])
    #expect(oldMove.moved.allSatisfy { $0.destination.matchesCurrent() })
    #expect(!FileManager.default.fileExists(atPath: old.file.path))
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
    #expect(try await reopened.prepareTrashRestore() == nil)
    let duplicate = try await reopened.executeTrashRestore(plan, confirmed: true, move: noRestore)
    #expect(duplicate.outcome == .blocked)
}

@Test("WAV と TXT/LAB・素材の複数選択の同じ原本を復元し、メモ・星・使用履歴・公開記録を保持")
func restoreAudioGroup() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, _, folder, _) = try await restoreFixture(tmp, names: ["voice.wav","voice.txt","voice.lab","image.png"])
    let wave = tmp.root.appending(path: "materials/voice.wav")
    try writeTestSound(wave, frames: 160)
    let initial = try await db.scan(.materials).items
    let voice = try #require(initial.first { $0.file.lastPathComponent == "voice.wav" })
    let image = try #require(initial.first { $0.file.lastPathComponent == "image.png" })
    try await db.update(id: voice.id, source: "", note: "original metadata")
    _ = try await db.toggleFavorite(id: voice.id)
    try await db.saveLicense(documented(), for: .asset(voice.id), confirming: true)
    let video = try tmp.file("works/work.mov")
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    try await db.editUsage(work, action: .use(voice.id))
    let post = try await db.savePost(checkOf(db, work, .x), date: "2026-02-14", url: "https://example.invalid/work", credits: "credit")
    let plan = try await db.prepareTrash([.asset(.materials,voice.id),.asset(.materials,image.id)])
    try #require(plan.fileCount == 4 && plan.canExecute)
    let trash = try await db.executeTrashAndScan(plan, in: .materials, confirmed: true) { moveToTestDestination($0, folder: folder) }
    #expect(trash.result.moved.count == 4 && trash.scan?.items.isEmpty == true)
    let restore = try #require(try await db.prepareTrashRestore())
    let result = try await db.restoreTrashAndScan(restore, confirmed: true)
    #expect(result.result.restoredCount == 4 && result.result.outcome == .completed)
    let item = try #require(result.scans[.materials]?.items.first { $0.id == voice.id })
    #expect(item.favorite && item.note == "original metadata")
    #expect(item.companions == voice.companions)
    #expect(item.appearances.first?.id == work)
    #expect(try await db.posts(version: work, platform: .x) == [post])
    #expect(try await db.trashMarkers().isEmpty)
    #expect(try await db.lastTrashRestoreBatch() == nil)
}

private enum RestoreBlock: CaseIterable, Sendable {
    case occupied, leafLink, parentReplaced, ancestorLink, missingTrash, changedTrash, trashLink, trashParentReplaced, disconnected
}

@Test("衝突・リンク・親の置換・切断・移動先の欠落/交換で新しい復元は開始しない", arguments: RestoreBlock.allCases)
private func restoreBlockers(_ change: RestoreBlock) async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png","b.png"])
    let a = try #require(items.first { $0.file.lastPathComponent == "a.png" })
    let b = try #require(items.first { $0.file.lastPathComponent == "b.png" })
    let plan = try await db.prepareTrash([.asset(.materials,a.id),.asset(.materials,b.id)])
    let moved = try await db.executeTrash(plan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    let receipt = try #require(moved.moved.last)
    let root = a.file.deletingLastPathComponent()
    let held = try canonicalRestore(tmp.file("held/seed").deletingLastPathComponent())
    switch change {
    case .occupied: try Data("new".utf8).write(to: receipt.original.file)
    case .leafLink: try FileManager.default.createSymbolicLink(at: receipt.original.file, withDestinationURL: receipt.destination.file)
    case .parentReplaced:
        try FileManager.default.moveItem(at: root, to: held.appending(path: "old-root"))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    case .ancestorLink:
        let saved = held.appending(path: "old-root")
        try FileManager.default.moveItem(at: root, to: saved)
        try FileManager.default.createSymbolicLink(at: root, withDestinationURL: saved)
    case .missingTrash: try FileManager.default.moveItem(at: receipt.destination.file, to: held.appending(path: "held.png"))
    case .changedTrash:
        try FileManager.default.moveItem(at: receipt.destination.file, to: held.appending(path: "held.png"))
        try Data("original".utf8).write(to: receipt.destination.file)
    case .trashLink:
        let saved = held.appending(path: "held.png")
        try FileManager.default.moveItem(at: receipt.destination.file, to: saved)
        try FileManager.default.createSymbolicLink(at: receipt.destination.file, withDestinationURL: saved)
    case .trashParentReplaced:
        let saved = held.appending(path: "old-trash")
        try FileManager.default.moveItem(at: folder, to: saved)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        // 元の実体を同じ名前で新しい親へ置いても、自動では戻さない。
        try FileManager.default.moveItem(at: saved.appending(path: receipt.destination.file.lastPathComponent), to: receipt.destination.file)
    case .disconnected: try FileManager.default.moveItem(at: root, to: held.appending(path: "off"))
    }
    let restore = try #require(try await db.prepareTrashRestore())
    #expect(!restore.canMove)
    #expect(restore.items.contains { if case .blocked = $0.availability { true } else { false } })
    let result = try await db.executeTrashRestore(restore, confirmed: true, move: noRestore)
    #expect(result.outcome == .blocked && result.restoredCount == 0)
    #expect(try await db.lastTrashRestoreBatch()?.entries.count == 2)
    #expect(!FileManager.default.fileExists(atPath: a.file.path))
    if change == .occupied { #expect(try Data(contentsOf: receipt.original.file) == Data("new".utf8)) }
    if change == .changedTrash { #expect(try Data(contentsOf: receipt.destination.file) == Data("original".utf8)) }
}

@Test("途中で復元先に別原本が作られたら上書きせず残りを止め、再試行は未復元だけ")
func restorePartialRetry() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png","b.png","c.png"])
    func item(_ name: String) throws -> Asset { try #require(items.first { $0.file.lastPathComponent == name }) }
    let a = try item("a.png"), b = try item("b.png"), c = try item("c.png")
    let plan = try await db.prepareTrash([.asset(.materials,a.id),.asset(.materials,b.id),.asset(.materials,c.id)])
    let moved = try await db.executeTrash(plan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    try #require(moved.moved.count == 3)
    let restore = try #require(try await db.prepareTrashRestore())
    let partial = try await db.restoreTrashAndScan(restore, confirmed: true) { request in
        if request.original.file == c.file { Issue.record("残りが移動された") }
        if request.original.file == b.file {
            do { try Data("conflict".utf8).write(to: b.file) }
            catch { Issue.record("fixture failed") }
        }
        return request.moveExclusively()
    }
    #expect(partial.result.outcome == .failed && partial.result.restoredCount == 1)
    #expect(partial.result.files.map(\.status).last == .unprocessed)
    #expect(try Data(contentsOf: b.file) == Data("conflict".utf8))
    #expect(try await db.lastTrashRestoreBatch()?.entries.map { $0.receipt.original.file } == [b.file,c.file])
    #expect(partial.scans[.materials]?.items.map(\.id) == [a.id])
    try FileManager.default.moveItem(at: b.file, to: folder.appending(path: "conflict.png"))
    let reopened = try Catalog(locations: tmp.locations)
    let next = try #require(try await reopened.prepareTrashRestore())
    #expect(next.items.map { $0.entry.receipt.original.file } == [b.file,c.file])
    let finished = try await reopened.restoreTrashAndScan(next, confirmed: true)
    #expect(finished.result.outcome == .completed && finished.result.restoredCount == 2)
    #expect(Set(finished.scans[.materials]?.items.map(\.id) ?? []) == [a.id,b.id,c.id])
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
}

@Test("確認後の手動復元は古い計画による移動を保留し、再走査で同じ原本だけ確認済みにする")
func restoreManualAndStalePlan() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png","b.png"])
    let plan = try await db.prepareTrash(items.map { .asset(.materials,$0.id) })
    let moved = try await db.executeTrash(plan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    let restore = try #require(try await db.prepareTrashRestore())
    let receipt = try #require(moved.moved.first)
    try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    // 旧移動先を別物が占有しても、手動復元した原本ではないので触らない。
    try Data("unrelated".utf8).write(to: receipt.destination.file)
    #expect(try await db.executeTrashRestore(restore, confirmed: true, move: noRestore).outcome == .blocked)
    let current = try #require(try await db.prepareTrashRestore())
    #expect(current.items.first?.availability == .alreadyRestored)
    _ = try await db.scan(.materials)
    let reconciled = try #require(try await db.prepareTrashRestore())
    #expect(reconciled.items.count == 1 && reconciled.items.first?.availability == .ready)
    let result = try await db.restoreTrashAndScan(reconciled, confirmed: true)
    #expect(result.result.restoredCount == 1 && result.result.outcome == .completed)
    #expect(try Data(contentsOf: receipt.destination.file) == Data("unrelated".utf8))
    #expect(try await db.lastTrashRestoreBatch() == nil)
}

@Test("移動結果の保存失敗・不明な前の操作後は旧バッチを誤って復元しない")
func restoreLastAttemptGuard() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png","b.png","c.png"])
    func item(_ name: String) throws -> Asset { try #require(items.first { $0.file.lastPathComponent == name }) }
    let a = try item("a.png"), b = try item("b.png"), c = try item("c.png")
    let first = try await db.prepareTrash([.asset(.materials,a.id)])
    let prior = try await db.executeTrash(first, confirmed: true) { moveToTestDestination($0, folder: folder) }
    #expect(try await db.lastTrashRestoreBatch()?.entries.map(\.receipt) == prior.moved)
    let ledger = tmp.locations.support.appending(path: "Library.sqlite")
    let connection = try Database(file: ledger)
    try connection.execute("CREATE TRIGGER reject_batch BEFORE INSERT ON trash_last_batch BEGIN SELECT RAISE(ABORT, 'synthetic'); END")
    let next = try await db.prepareTrash([.asset(.materials,b.id)])
    let moved = try await db.executeTrash(next, confirmed: true) { moveToTestDestination($0, folder: folder) }
    #expect(moved.recordingFailed && moved.moved.count == 1)
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
    #expect(try await reopened.prepareTrashRestore() == nil)
    #expect(try await reopened.lastTrashAttempt() != nil)
    // 失敗した移動で不明状態が解除され、古い a のバッチが再表示されない。
    try connection.execute("DROP TRIGGER reject_batch")
    let third = try await reopened.prepareTrash([.asset(.materials,c.id)])
    _ = try await reopened.executeTrash(third, confirmed: true) { _ in TrashMoveOutcome(destination: nil, error: "synthetic") }
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
    _ = try await reopened.scan(.materials)
    let final = try await reopened.prepareTrash([.asset(.materials,c.id)])
    let newest = try await reopened.executeTrash(final, confirmed: true) { moveToTestDestination($0, folder: folder) }
    #expect(try await reopened.lastTrashRestoreBatch()?.entries.map(\.receipt) == newest.moved)
    #expect(try await reopened.lastTrashAttempt() == nil)
}

@Test("移動マーカーの取引がロールバックしても確認済みの直前受領証から復元できる")
func restoreMarkerWriteFailure() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png"])
    let a = try #require(items.first)
    let plan = try await db.prepareTrash([.asset(.materials,a.id)])
    let ledger = tmp.locations.support.appending(path: "Library.sqlite")
    let connection = try Database(file: ledger)
    try connection.execute("CREATE TRIGGER reject_marker BEFORE INSERT ON trash_markers BEGIN SELECT RAISE(ROLLBACK, 'synthetic'); END")
    let moved = try await db.executeTrash(plan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    #expect(moved.recordingFailed && moved.moved.count == 1)
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.lastTrashRestoreBatch()?.entries.map(\.receipt) == moved.moved)
    #expect(try await reopened.scan(.materials).items.isEmpty)
    let restore = try #require(try await reopened.prepareTrashRestore())
    let refresh = try await reopened.restoreTrashAndScan(restore, confirmed: true)
    #expect(refresh.result.outcome == .completed && refresh.scans[.materials]?.items.first?.id == a.id)
    #expect(try await reopened.trashMarkers().isEmpty)
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
}

@Test("OSの移動結果が未確認で元の原本も不明なら、旧操作の復元を保留する")
func restoreUnknownMoveGuard() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png","b.png"])
    let a = try #require(items.first { $0.file.lastPathComponent == "a.png" })
    let b = try #require(items.first { $0.file.lastPathComponent == "b.png" })
    let first = try await db.prepareTrash([.asset(.materials,a.id)])
    _ = try await db.executeTrash(first, confirmed: true) { moveToTestDestination($0, folder: folder) }
    #expect(try await db.lastTrashRestoreBatch() != nil)
    let next = try await db.prepareTrash([.asset(.materials,b.id)])
    let unknown = try await db.executeTrash(next, confirmed: true) { file in
        _ = moveToTestDestination(file, folder: folder)
        return TrashMoveOutcome(destination: nil, error: "unknown synthetic outcome")
    }
    #expect(unknown.moved.isEmpty && unknown.outcome == .failed)
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
    #expect(try await reopened.lastTrashAttempt() != nil)
}

@Test("v7の移動マーカーから古い操作を推測せず、v8バックアップから確認済み直前バッチを復元")
func restoreBatchMigrationBackup() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["old.png","new.png"])
    let old = try #require(items.first { $0.file.lastPathComponent == "old.png" })
    let fresh = try #require(items.first { $0.file.lastPathComponent == "new.png" })
    let oldPlan = try await db.prepareTrash([.asset(.materials,old.id)])
    let oldMove = try await db.executeTrash(oldPlan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    try #require(oldMove.moved.count == 1)
    let connection = try Database(file: tmp.locations.support.appending(path: "Library.sqlite"))
    try connection.execute("DROP TABLE trash_last_batch; DROP TABLE trash_last_attempt; PRAGMA user_version=7;")
    let migrated = try Catalog(locations: tmp.locations)
    #expect(try connection.query("PRAGMA user_version") { sqlite3_column_int($0, 0) } == [8])
    #expect(try await migrated.trashMarkers().count == 1)
    #expect(try await migrated.prepareTrashRestore() == nil)
    let newPlan = try await migrated.prepareTrash([.asset(.materials,fresh.id)])
    let moved = try await migrated.executeTrash(newPlan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    try #require(moved.moved.count == 1)
    let domain = "test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let backup = tmp.root.appending(path: "backup", directoryHint: .isDirectory)
    try await migrated.backup(to: backup, preferences: PersonalSettings(defaults))
    let restoredLedger = TestStorage()
    defer { try? restoredLedger.remove() }
    let parent = restoredLedger.locations.support.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try Catalog.restore(from: backup, into: parent)
    try Catalog.activateRestore(at: restoredLedger.locations, defaults: defaults)
    let reopened = try Catalog(locations: restoredLedger.locations)
    let restore = try #require(try await reopened.prepareTrashRestore())
    #expect(restore.items.map { $0.entry.receipt } == moved.moved && restore.canMove)
    let refresh = try await reopened.restoreTrashAndScan(restore, confirmed: true)
    #expect(refresh.result.outcome == .completed && refresh.result.restoredCount == 1)
    #expect(refresh.scans[.materials]?.items.map(\.id) == [fresh.id])
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
    #expect(oldMove.moved.first?.destination.matchesCurrent() == true)
}

@Test("カーネルの RENAME_EXCL は照合後に出現した同名ファイルを上書きしない")
func restoreExclusiveKernelNoOverwrite() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let from = try canonicalRestore(tmp.file("from/source.png"))
    let to = try canonicalRestore(tmp.file("to/target.png"))
    try Data("occupant-created-after-check".utf8).write(to: to)
    let fromFD = open(from.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    try #require(fromFD >= 0)
    defer { close(fromFD) }
    let toFD = open(to.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
    try #require(toFD >= 0)
    defer { close(toFD) }
    #expect(TrashRestoreMove.exclusiveRename(from: fromFD, name: from.lastPathComponent, to: toFD, name: to.lastPathComponent) != nil)
    #expect(try Data(contentsOf: from) == Data("original".utf8))
    #expect(try Data(contentsOf: to) == Data("occupant-created-after-check".utf8))
}

@Test("確認直後に復元先の親がリンクへ変わった場合も移動しない")
func restoreParentChangedAtOperation() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png"])
    let a = try #require(items.first)
    let plan = try await db.prepareTrash([.asset(.materials,a.id)])
    let moved = try await db.executeTrash(plan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    let receipt = try #require(moved.moved.first)
    let restore = try #require(try await db.prepareTrashRestore())
    try #require(restore.canMove)
    let parent = a.file.deletingLastPathComponent(), held = folder.appending(path: "held-dir", directoryHint: .isDirectory)
    let refresh = try await db.restoreTrashAndScan(restore, confirmed: true) { request in
        do {
            try FileManager.default.moveItem(at: parent, to: held)
            try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: held)
        } catch { Issue.record("fixture failed") }
        return request.moveExclusively()
    }
    #expect(refresh.result.outcome == .failed && refresh.result.restoredCount == 0)
    #expect(receipt.destination.matchesCurrent())
    #expect(!FileManager.default.fileExists(atPath: held.appending(path: a.file.lastPathComponent).path))
    #expect(try await db.lastTrashRestoreBatch()?.entries.count == 1)
}

@Test("手動で戻した原本は確認して、衝突がある場合は残りを開始しない")
func restoreManualWithInitialBlock() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items, folder, _) = try await restoreFixture(tmp, names: ["a.png","b.png","c.png"])
    let plan = try await db.prepareTrash(items.map { .asset(.materials,$0.id) })
    let moved = try await db.executeTrash(plan, confirmed: true) { moveToTestDestination($0, folder: folder) }
    let manual = try #require(moved.moved.first)
    let conflicted = try #require(moved.moved.last)
    try FileManager.default.moveItem(at: manual.destination.file, to: manual.original.file)
    try Data("occupant".utf8).write(to: conflicted.original.file)
    let restore = try #require(try await db.prepareTrashRestore())
    #expect(restore.canExecute && !restore.canMove)
    let result = try await db.executeTrashRestore(restore, confirmed: true, move: noRestore)
    #expect(result.outcome == .blocked && result.restoredCount == 1)
    #expect(try await db.lastTrashRestoreBatch()?.entries.count == 2)
    #expect(try Data(contentsOf: conflicted.original.file) == Data("occupant".utf8))
}
