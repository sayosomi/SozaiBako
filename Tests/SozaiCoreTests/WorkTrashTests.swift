import Foundation
import SQLite3
@testable import SozaiCore
import Testing

private func canonicalWorkTrash(_ file: URL) throws -> URL {
    let values = try file.resourceValues(forKeys: [.canonicalPathKey])
    return URL(fileURLWithPath: values.canonicalPath ?? file.resolvingSymlinksInPath().path, isDirectory: file.hasDirectoryPath)
}

private func fakeWorkTrash(_ file: URL, in folder: URL) -> TrashMoveOutcome {
    let target = folder.appending(path: UUID().uuidString + "-" + file.lastPathComponent)
    do {
        try FileManager.default.moveItem(at: file, to: target)
        return TrashMoveOutcome(destination: target, error: nil)
    } catch { return TrashMoveOutcome(destination: nil, error: error.localizedDescription) }
}

private struct WorkTrashFixture {
    let db: Catalog
    let work: Int64
    let short: Int64
    let other: Int64
    let candidate: Int64
    let info: WorkInfo
    let first: URL
    let firstDRT: URL
    let second: URL
    let secondDRT: URL
    let cover: URL
    let subtitle: URL
    let project: URL
    let source: Asset
    let destination: URL
    let folders: LibraryFolders
}

private func workTrashFixture(_ tmp: TestStorage) async throws -> WorkTrashFixture {
    let root = try canonicalWorkTrash(tmp.file("works/seed").deletingLastPathComponent())
    let manual = try canonicalWorkTrash(tmp.file("external/seed").deletingLastPathComponent())
    let first = root.appending(path: "main.mov"), firstDRT = root.appending(path: "main.drt")
    let second = manual.appending(path: "short.mov"), secondDRT = manual.appending(path: "short-manual.drt")
    let other = root.appending(path: "other.mov"), candidate = root.appending(path: "unregistered.mov")
    for video in [first, second, other, candidate] { try await makeMovie(video, vertical: video == second) }
    for drt in [firstDRT, secondDRT] { try archiveFixture(drt) }
    let cover = try canonicalWorkTrash(tmp.file("common/cover.png"))
    let subtitle = try canonicalWorkTrash(tmp.file("common/subtitle.srt"))
    let project = try canonicalWorkTrash(tmp.file("external/project.drp"))
    let material = try tmp.file("materials/source.wav")
    let destination = try canonicalWorkTrash(tmp.file("substitute/seed").deletingLastPathComponent())
    var folders = LibraryFolders()
    try folders.choose(root, for: .works)
    try folders.choose(material.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    var info = WorkInfo(video: first)
    info.name = "作品"; info.memo = "metadata"; info.cover = cover; info.subtitles = [subtitle]; info.project = project.path
    let work = try await db.saveWork(video: first, info: info)
    try await db.saveVersion(work: work, video: first, name: "本編", drt: firstDRT, editing: work)
    let short = try await db.saveVersion(work: work, video: second, name: "ショート", drt: secondDRT)
    let otherID = try await db.saveWork(video: other, info: WorkInfo(video: other))
    let source = try #require(try await db.scan(.materials).items.first)
    try await db.editUsage(work, action: .use(source.id))
    let scan = try await db.scan(.works)
    let candidateID = try #require(scan.items.first { $0.file == candidate && $0.work == nil }?.id)
    return WorkTrashFixture(db: db, work: work, short: short, other: otherID, candidate: candidateID, info: info,
                            first: first, firstDRT: firstDRT, second: second, secondDRT: secondDRT,
                            cover: cover, subtitle: subtitle, project: project, source: source, destination: destination, folders: folders)
}

@Test("作品の表示中の版は2ファイル、作品全体は6ファイル。複数選択・未登録・外部登録の対象を固定")
func workTrashVisibleScopes() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let f = try await workTrashFixture(tmp)
    let scan = try await f.db.scan(.works)
    let work = try #require(scan.items.first { $0.id == f.work })
    let other = try #require(scan.items.first { $0.id == f.other })
    let candidate = try #require(scan.items.first { $0.id == f.candidate })
    var selection = AssetSelection()
    selection.setMultiple(true, in: scan.items)
    selection.selectGroup([work, other, candidate])
    let active = [work.id: f.short]
    let one = try #require(TrashSelection(library: .works, selection: selection, visible: [work], activeVersions: active))
    #expect(one.targets == [.version(work: f.work, version: f.short)])
    let plan = try await f.db.prepareTrash(one.targets)
    #expect(one.matchesPlan(plan) && plan.canExecute && plan.files == [f.second, f.secondDRT])
    #expect(plan.files.allSatisfy(plan.isOutsideManagedFolders))
    let whole = try #require(TrashSelection(library: .works, selection: selection, visible: [work], activeVersions: active, scope: .wholeWork))
    let all = try await f.db.prepareTrash(whole.targets)
    #expect(whole.matchesPlan(all) && all.canExecute && all.fileCount == 6)
    #expect(all.files == [f.first,f.firstDRT,f.second,f.secondDRT,f.cover,f.subtitle])
    let multiple = try #require(TrashSelection(library: .works, selection: selection, visible: [candidate, work], activeVersions: active))
    #expect(multiple.targets == [.candidate(f.candidate), .version(work: f.work, version: f.short)])
    let multiPlan = try await f.db.prepareTrash(multiple.targets)
    #expect(multiple.matchesPlan(multiPlan) && multiPlan.canExecute && multiPlan.files == [candidate.file,f.second,f.secondDRT])
    #expect(TrashSelection(library: .works, selection: selection, visible: [work], activeVersions: [work.id:f.work]) != one)
    let cancelled = try await f.db.executeTrashAndScan(multiPlan, in: .works, confirmed: false) { _ in
        Issue.record("cancel moved files")
        return TrashMoveOutcome(destination: nil, error: "unexpected")
    }
    #expect(cancelled.result.outcome == .cancelled && cancelled.scan == nil)
    #expect(try await f.db.trashMarkers().isEmpty)
    let moved = try await f.db.executeTrashAndScan(multiPlan, in: .works, confirmed: true) { fakeWorkTrash($0, in: f.destination) }
    #expect(moved.result.outcome == .completed && moved.result.moved.count == 3)
    #expect(moved.scan?.items.first { $0.id == f.work }?.versions.map(\.id) == [f.work])
    #expect(moved.scan?.items.contains { $0.id == f.candidate } == false)
    #expect(moved.scan?.items.contains { $0.id == f.other } == true)
    #expect(all.files.filter { !multiPlan.files.contains($0) }.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    #expect(try await f.db.rawVersions().contains { $0.id == f.short })
    #expect(try await f.db.prepareTrash([.work(f.work)]).canExecute == false)
    for receipt in moved.result.moved {
        try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    }
    let restored = try await f.db.scan(.works)
    #expect(restored.items.first { $0.id == f.work }?.versions.map(\.id) == [f.work,f.short])
    #expect(restored.items.contains { $0.id == f.candidate && $0.work == nil })
    #expect(try await f.db.trashMarkers().isEmpty)
}

@Test("作品全体の部分移動・再起動・再検出・外部関連の復元でも版と履歴を保持")
func workTrashPartialRestore() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let f = try await workTrashFixture(tmp)
    let post = try await f.db.savePost(checkOf(f.db, f.work, .x), date: "2026-02-14", url: "https://example.invalid/work", credits: "credits")
    try await f.db.refreshUsage()
    let before = try await f.db.versionList()
    let plan = try await f.db.prepareTrash([.work(f.work)])
    try #require(plan.canExecute)
    let partial = try await f.db.executeTrashAndScan(plan, in: .works, confirmed: true) { file in
        if file == f.second { return TrashMoveOutcome(destination: nil, error: "synthetic failure") }
        return fakeWorkTrash(file, in: f.destination)
    }
    #expect(partial.result.outcome == .failed && partial.result.moved.count == 2)
    #expect(partial.scan?.items.first { $0.id == f.work }?.versions.map(\.id) == [f.short])
    #expect(try await f.db.posts(version: f.work, platform: .x) == [post])
    let reopened = try Catalog(locations: tmp.locations)
    try await makeMovie(f.first, vertical: false)
    try archiveFixture(f.firstDRT)
    let replaced = try await reopened.scan(.works)
    #expect(replaced.trashConflicts == [f.firstDRT,f.first].sorted { $0.path < $1.path })
    #expect(replaced.items.first { $0.id == f.work }?.versions.map(\.id) == [f.short])
    #expect(try await reopened.detectExports {}.changed.isEmpty)
    try await reopened.refreshUsage()
    #expect(try await reopened.versionList().first { $0.id == f.work }?.history.used == before.first { $0.id == f.work }?.history.used)
    #expect(try await reopened.rawVersions().count == before.count)
    #expect(try await reopened.prepareTrash([.version(work: f.work, version: f.short)]).canExecute)
    #expect(try await reopened.prepareTrash([.work(f.work)]).canExecute == false)
    for receipt in partial.result.moved {
        try FileManager.default.moveItem(at: receipt.original.file, to: f.destination.appending(path: "new-" + receipt.original.file.lastPathComponent))
        try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    }
    #expect(try await reopened.scan(.works).items.first { $0.id == f.work }?.versions.map(\.id) == [f.work,f.short])
    #expect(try await reopened.detectExports {}.changed.isEmpty)
    #expect(try await reopened.trashMarkers().isEmpty)
    let complete = try await reopened.prepareTrash([.work(f.work)])
    let moved = try await reopened.executeTrashAndScan(complete, in: .works, confirmed: true) { fakeWorkTrash($0, in: f.destination) }
    #expect(moved.result.outcome == .completed && moved.result.moved.count == 6)
    #expect(moved.scan?.items.contains { $0.id == f.work } == false)
    #expect(moved.scan?.items.contains { $0.id == f.other } == true)
    #expect(try await reopened.works()[f.work] == f.info)
    #expect(try await reopened.posts(version: f.work, platform: .x) == [post])
    #expect(FileManager.default.fileExists(atPath: f.project.path) && FileManager.default.fileExists(atPath: f.source.file.path))
    // 本体だけを先に復元し、外部の共通ファイルと DRT は復元待ちを表示。
    let receipt = try #require(moved.result.moved.first { $0.original.file == f.first })
    try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    try Data("replacement".utf8).write(to: f.cover)
    let reopenedAgain = try Catalog(locations: tmp.locations)
    let visible = try #require(try await reopenedAgain.scan(.works).items.first { $0.id == f.work })
    #expect(visible.versions.map(\.id) == [f.work] && visible.work == f.info)
    #expect(visible.availableWorkCover == nil && visible.workTrashPending == [f.cover,f.subtitle].sorted { $0.path < $1.path })
    #expect(visible.workFileGroup(for: f.first)?.relation.awaitingRestore == f.firstDRT)
    try FileManager.default.moveItem(at: f.cover, to: f.destination.appending(path: "new-cover.png"))
    for rest in moved.result.moved where rest.original.file != f.first {
        try FileManager.default.moveItem(at: rest.destination.file, to: rest.original.file)
    }
    let restored = try #require(try await reopenedAgain.scan(.works).items.first { $0.id == f.work })
    #expect(restored.work == f.info && restored.versions.map(\.id) == [f.work,f.short])
    #expect(restored.availableWorkCover == f.cover && restored.workTrashPending.isEmpty)
    #expect(try await reopenedAgain.detectExports {}.changed.isEmpty)
    try await reopenedAgain.refreshUsage()
    #expect(try await reopenedAgain.versionList() == before)
    #expect(try await reopenedAgain.trashMarkers().isEmpty)
}

@Test("作品共通の同じ役割を複数記録し、一部復元しても別の原本の保護は残る")
func workTrashMultiCommon() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let f = try await workTrashFixture(tmp)
    let anotherSubtitle = try canonicalWorkTrash(tmp.file("common/another.srt"))
    let related = try canonicalWorkTrash(tmp.file("common/related.txt"))
    var info = f.info
    info.subtitles.append(anotherSubtitle)
    info.related = [related, related, f.cover]
    try await f.db.saveWork(video: f.first, info: info, editing: f.work)
    let plan = try await f.db.prepareTrash([.work(f.work)])
    try #require(plan.canExecute && plan.fileCount == 8)
    let result = try await f.db.executeTrash(plan, confirmed: true) { fakeWorkTrash($0, in: f.destination) }
    #expect(result.outcome == .completed && result.moved.count == 8)
    #expect(try await f.db.trashMarkers().count == 9)
    let restored = try #require(result.moved.first { $0.original.file == anotherSubtitle })
    try FileManager.default.moveItem(at: restored.destination.file, to: restored.original.file)
    let reopened = try Catalog(locations: tmp.locations)
    _ = try await reopened.scan(.works)
    #expect(try await reopened.trashMarkers().filter { $0.role == .subtitle }.map(\.file) == [f.subtitle])
    #expect(try await reopened.trashMarkers().filter { $0.role == .related }.count == 2)
    #expect(try await reopened.works()[f.work] == info)
}

@Test("v6 の実移動記録と未確定の移動前記録を v7 へ移行し同じ原本を復元")
func workTrashMarkerMigrationV6() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let first = try canonicalWorkTrash(tmp.file("materials/a.png"))
    let second = try canonicalWorkTrash(tmp.file("materials/b.png"))
    let dest = try canonicalWorkTrash(tmp.file("substitute/seed").deletingLastPathComponent())
    var scope = LibraryFolders()
    try scope.choose(first.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let original = try await db.scan(.materials).items
    let firstID = try #require(original.first { $0.file == first }?.id)
    let secondID = try #require(original.first { $0.file == second }?.id)
    let plan = try await db.prepareTrash([.asset(.materials, firstID), .asset(.materials, secondID)])
    let held = dest.appending(path: "uncertain.png")
    let result = try await db.executeTrash(plan, confirmed: true) { file in
        if file == second {
            do { try FileManager.default.moveItem(at: file, to: held) }
            catch { Issue.record("fixture move failed") }
            return TrashMoveOutcome(destination: nil, error: "no receipt")
        }
        return fakeWorkTrash(file, in: dest)
    }
    #expect(result.moved.count == 1)
    let ledger = tmp.locations.support.appending(path: "Library.sqlite")
    let connection = try Database(file: ledger)
    try connection.execute("""
        BEGIN IMMEDIATE;
        DROP INDEX trash_markers_path;
        DROP INDEX trash_intents_path;
        ALTER TABLE trash_markers RENAME TO marks7;
        ALTER TABLE trash_intents RENAME TO intents7;
        CREATE TABLE trash_markers(asset INTEGER NOT NULL REFERENCES assets(id), role TEXT NOT NULL, path TEXT NOT NULL, receipt TEXT NOT NULL, PRIMARY KEY(asset,role));
        CREATE TABLE trash_intents(asset INTEGER NOT NULL REFERENCES assets(id), role TEXT NOT NULL, path TEXT NOT NULL, original TEXT NOT NULL, operation TEXT NOT NULL, PRIMARY KEY(asset,role));
        INSERT INTO trash_markers SELECT * FROM marks7;
        INSERT INTO trash_intents SELECT * FROM intents7;
        DROP TABLE marks7;
        DROP TABLE intents7;
        PRAGMA user_version=6;
        COMMIT;
        """)
    let domain = "test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer { defaults.removePersistentDomain(forName: domain) }
    let backup = tmp.root.appending(path: "backup", directoryHint: .isDirectory)
    try await db.backup(to: backup, preferences: PersonalSettings(defaults))
    let restoredLedger = TestStorage()
    defer { try? restoredLedger.remove() }
    let parent = restoredLedger.locations.support.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try Catalog.restore(from: backup, into: parent)
    try Catalog.activateRestore(at: restoredLedger.locations, defaults: defaults)
    let fromBackup = try Catalog(locations: restoredLedger.locations)
    #expect(try await fromBackup.trashMarkers().count == 2)
    #expect(try await fromBackup.scan(.materials).items.isEmpty)
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try connection.query("PRAGMA user_version") { sqlite3_column_int($0, 0) } == [13])
    #expect(try await reopened.trashMarkers().count == 2)
    #expect(try await reopened.trashMarkers().filter { $0.operation != nil }.count == 1)
    #expect(try await reopened.scan(.materials).items.isEmpty)
    let receipt = try #require(result.moved.first)
    try FileManager.default.moveItem(at: receipt.destination.file, to: first)
    try FileManager.default.moveItem(at: held, to: second)
    #expect(try await reopened.scan(.materials).items.map(\.id) == original.map(\.id))
    #expect(try await reopened.trashMarkers().isEmpty)
}

@Test("作品の移動記録保存失敗でも書き出し検出が同名別原本を旧版に関連付けない")
func workTrashReceiptFailure() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let f = try await workTrashFixture(tmp)
    let original = try await f.db.rawVersions()
    let plan = try await f.db.prepareTrash([.version(work: f.work, version: f.work)])
    let ledger = tmp.locations.support.appending(path: "Library.sqlite")
    let connection = try Database(file: ledger)
    // 最終記録を含む取引ごと失敗。移動前の別取引は残る。
    try connection.execute("CREATE TRIGGER reject_work_receipt BEFORE INSERT ON trash_markers BEGIN SELECT RAISE(ROLLBACK, 'synthetic error'); END")
    let otherFile = try #require(original.first { $0.id == f.other }?.video)
    let refresh = try await f.db.executeTrashAndScan(plan, in: .works, confirmed: true) { file in
        let result = fakeWorkTrash(file, in: f.destination)
        do { try FileManager.default.copyItem(at: otherFile, to: file) }
        catch { Issue.record("fixture replacement failed") }
        return result
    }
    #expect(refresh.result.recordingFailed && refresh.result.moved.count == 1)
    #expect(refresh.scan?.items.first { $0.id == f.work }?.versions.map(\.id) == [f.short])
    let reopened = try Catalog(locations: tmp.locations)
    let report = try await reopened.detectExports {}
    #expect(report.changed.isEmpty && report.conflicts.contains(f.firstDRT))
    #expect(try await reopened.rawVersions() == original)
    #expect(try await reopened.scan(.works).trashConflicts == [f.first])
    await #expect(throws: CatalogError.invalidFile) {
        try await reopened.saveVersion(work: f.work, video: f.first, name: "replacement", drt: f.firstDRT, editing: f.work)
    }
    let receipt = try #require(refresh.result.moved.first)
    try FileManager.default.moveItem(at: f.first, to: f.destination.appending(path: "new.mov"))
    try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
    let restored = try #require(try await reopened.scan(.works).items.first { $0.id == f.work })
    #expect(restored.versions.map(\.id) == [f.work,f.short])
    #expect(try await reopened.trashMarkers().isEmpty)
    #expect(try await reopened.detectExports {}.changed.isEmpty)
}

@Test("選択版と作品全体の直前の実移動を復元し、管理外付属と履歴を維持")
func restoreWorkScopes() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let f = try await workTrashFixture(tmp)
    let before = try await f.db.versionList()
    let narrow = try await f.db.prepareTrash([.version(work: f.work, version: f.short)])
    let first = try await f.db.executeTrashAndScan(narrow, in: .works, confirmed: true) { fakeWorkTrash($0, in: f.destination) }
    #expect(first.result.moved.count == 2)
    let firstRestore = try #require(try await f.db.prepareTrashRestore())
    #expect(firstRestore.items.count == 2)
    let restored = try await f.db.restoreTrashAndScan(firstRestore, confirmed: true)
    #expect(restored.result.outcome == .completed && restored.result.restoredCount == 2)
    #expect(restored.scans[.works]?.items.first { $0.id == f.work }?.versions.map(\.id) == [f.work,f.short])
    let wide = try await f.db.prepareTrash([.work(f.work), .candidate(f.candidate)])
    let moved = try await f.db.executeTrashAndScan(wide, in: .works, confirmed: true) { fakeWorkTrash($0, in: f.destination) }
    #expect(moved.result.moved.count == 7)
    let reopened = try Catalog(locations: tmp.locations)
    let plan = try #require(try await reopened.prepareTrashRestore())
    #expect(plan.items.count == 7)
    let refresh = try await reopened.restoreTrashAndScan(plan, confirmed: true)
    #expect(refresh.result.outcome == .completed && refresh.result.restoredCount == 7)
    #expect(refresh.scans[.works]?.items.first { $0.id == f.work }?.work == f.info)
    #expect(refresh.scans[.works]?.items.contains { $0.id == f.candidate && $0.work == nil } == true)
    #expect(refresh.scans[.works]?.items.contains { $0.id == f.other } == true)
    #expect(try await reopened.detectExports {}.changed.isEmpty)
    #expect(try await reopened.versionList() == before)
    #expect(try await reopened.trashMarkers().isEmpty)
    #expect(FileManager.default.fileExists(atPath: f.project.path) && FileManager.default.fileExists(atPath: f.source.file.path))
    #expect(try await reopened.lastTrashRestoreBatch() == nil)
}

@Test("管理外の版も置き換えられた親へ戻した原本は復元済みにせず台帳を守る")
func restoreExternalWorkIntoReplacedParent() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let f = try await workTrashFixture(tmp)
    let plan = try await f.db.prepareTrash([.version(work: f.work, version: f.short)])
    let moved = try await f.db.executeTrash(plan, confirmed: true) { fakeWorkTrash($0, in: f.destination) }
    try #require(moved.moved.count == 2)
    let parent = f.second.deletingLastPathComponent()
    let held = f.destination.appending(path: "old-parent", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: parent, to: held)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: false)
    for receipt in moved.moved {
        try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file)
        #expect(try receipt.original.samePersistedOriginal(as: TrashFileIdentity.read(receipt.original.file)))
    }
    let scan = try await f.db.scan(.works)
    #expect(scan.items.first { $0.id == f.work }?.versions.map(\.id) == [f.work])
    #expect(Set(scan.trashConflicts) == [f.second,f.secondDRT])
    #expect(try await f.db.lastTrashRestoreBatch()?.entries.count == 2)
    #expect(try await f.db.prepareTrashRestore()?.canMove == false)
    let replacement = f.destination.appending(path: "replacement-parent", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: parent, to: replacement)
    try FileManager.default.moveItem(at: held, to: parent)
    for receipt in moved.moved {
        try FileManager.default.moveItem(at: replacement.appending(path: receipt.original.file.lastPathComponent), to: receipt.original.file)
    }
    #expect(try await f.db.scan(.works).items.first { $0.id == f.work }?.versions.map(\.id) == [f.work,f.short])
    #expect(try await f.db.lastTrashRestoreBatch() == nil)
}

@Test("親の版をゴミ箱に移した作品にも残りの版で制作作品を設定し、再読込後も同じ選択を使える")
func productionWorkWithMovedParent() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let f = try await workTrashFixture(tmp)
    _ = try tmp.file("materials/record.vpp")
    let source = try #require(try await f.db.scan(.materials).items.first { $0.media == .project })
    let plan = try await f.db.prepareTrash([.version(work: f.work, version: f.work)])
    let moved = try await f.db.executeTrashAndScan(plan, in: .works, confirmed: true) {
        fakeWorkTrash($0, in: f.destination)
    }
    #expect(moved.result.outcome == .completed)
    let selected = try #require(try await f.db.productionWorks().first { $0.id == f.work })
    #expect(selected.video == f.second)
    try await f.db.changeProduction([source], to: .work(selected))
    let updated = try #require(try await f.db.scan(.materials).items.first { $0.id == source.id })
    let work = try #require(updated.audioProjects.first?.work)
    #expect(work == selected)
    try await f.db.changeProduction([updated], to: .work(work))
}
