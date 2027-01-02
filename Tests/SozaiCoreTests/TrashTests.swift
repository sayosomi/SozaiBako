import Darwin
import Foundation
@testable import SozaiCore
import Testing

private func canonical(_ path: URL) throws -> URL {
    let values = try path.resourceValues(forKeys: [.canonicalPathKey])
    return URL(fileURLWithPath: values.canonicalPath ?? path.resolvingSymlinksInPath().path, isDirectory: path.hasDirectoryPath)
}

private func substituteTrash(_ file: URL, to directory: URL) -> TrashMoveOutcome {
    let target = directory.appending(path: UUID().uuidString + "-" + file.lastPathComponent, directoryHint: .notDirectory)
    do {
        try FileManager.default.moveItem(at: file, to: target)
        return TrashMoveOutcome(destination: target, error: nil)
    } catch { return TrashMoveOutcome(destination: nil, error: error.localizedDescription) }
}

private func verifyNoMove(_ file: URL) -> TrashMoveOutcome {
    Issue.record("保留中に移動処理が呼ばれた")
    return TrashMoveOutcome(destination: nil, error: "unexpected")
}

private func audioFixture(_ tmp: TestStorage, companions: Bool = true) async throws -> (Catalog, Asset, URL, LibraryFolders) {
    let body = try tmp.file("materials/level/voice.wav")
    try writeTestSound(body, frames: 160)
    if companions {
        _ = try tmp.file("materials/level/voice.txt")
        _ = try tmp.file("materials/level/voice.lab")
    }
    let fakeTrash = try canonical(tmp.file("substitute/marker").deletingLastPathComponent())
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.choose(body.deletingLastPathComponent().deletingLastPathComponent(), for: .materials)
    try await db.save(scope)
    let asset = try #require(try await db.scan(.materials).items.first)
    return (db, asset, fakeTrash, scope)
}

@Test("確認済み音声一式・単体・重複・キャンセル・警告・実移動先の同一性、台帳と履歴の保全")
func trashWholeAudio() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, voice, destination, _) = try await audioFixture(tmp)
    _ = try tmp.file("materials/image.png")
    _ = try tmp.file("materials/left.wav")
    let items = try await db.scan(.materials).items
    let image = try #require(items.first { $0.file.lastPathComponent == "image.png" })
    let left = try #require(items.first { $0.file.lastPathComponent == "left.wav" })
    let video = try tmp.file("works/work.mov")
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    try await db.editUsage(work, action: .use(voice.id))
    let post = try await db.savePost(checkOf(db, work, .x), date: "2026-02-14", url: "https://example.invalid/synthetic", credits: "test")
    try await db.update(id: voice.id, source: "", note: "keep")
    let ledger = try await db.assets(in: .materials)
    let plan = try await db.prepareTrash([.asset(.materials, voice.id), .asset(.materials, image.id), .asset(.materials, voice.id)])
    #expect(plan.canExecute && plan.fileCount == 4 && plan.groups.count == 2)
    #expect(plan.files.map(\.lastPathComponent) == ["voice.wav","voice.txt","voice.lab","image.png"])
    #expect(plan.groups[0].entries.map(\.role) == [.body,.txt,.lab])
    #expect(plan.usage.count == 1 && plan.usage.first?.work == work && plan.usage.first?.files == [voice.file])
    let cancelled = try await db.executeTrash(plan, confirmed: false, move: verifyNoMove)
    #expect(cancelled.outcome == .cancelled && cancelled.files.allSatisfy { $0.status == .unprocessed })
    #expect(plan.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    #expect(try await db.assets(in: .materials) == ledger)
    let result = try await db.executeTrash(plan, confirmed: true) { substituteTrash($0, to: destination) }
    #expect(result.outcome == .completed && result.moved.count == 4 && result.needsRescan)
    for receipt in result.moved {
        #expect(!FileManager.default.fileExists(atPath: receipt.original.file.path))
        #expect(receipt.destination.matchesCurrent() && receipt.original.sameOriginal(as: receipt.destination))
        #expect(receipt.original.parentsMatch())
    }
    #expect(try await db.assets(in: .materials) == ledger)
    #expect(try await db.scan(.materials).items.map(\.id) == [left.id])
    #expect(try await db.versionList().first?.history.used.first?.asset == voice.id)
    #expect(try await db.posts(version: work, platform: .x) == [post])
    // 復元処理の実装は別 Issue。ここでは自作ファイルを元の場所へ戻す再走査のみを確認する。
    for receipt in result.moved { try FileManager.default.moveItem(at: receipt.destination.file, to: receipt.original.file) }
    let restored = try await db.scan(.materials).items
    #expect(Set(restored.map(\.id)) == Set(ledger.map(\.id)))
    #expect(restored.first { $0.id == voice.id }?.note == "keep")
    #expect(try await db.versionList().first?.history.used.first?.asset == voice.id)
}

@Test("濁点を含む同名の音声と連番のうち、選んだ本体とその TXT・LAB だけを移動する", arguments: [false, true])
func trashComposedAudio(duplicate: Bool) async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let base = ProcessInfo.processInfo.environment["SOZAI_GROUP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? tmp.root
    let parent = base.appending(path: UUID().uuidString)
    let folder = parent.appending(path: "audio")
    let trash = parent.appending(path: "substitute")
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: parent) }
    try fm.createDirectory(at: trash, withIntermediateDirectories: true)
    let destination = try canonical(trash)
    // URL の生成時に分解されないよう POSIX で合成形の名前を作る。
    for stem in ["げんこう", "げんこう-2"] {
        for ext in ["wav", "txt", "lab"] {
            let path = (folder.path + "/" + stem + "." + ext).precomposedStringWithCanonicalMapping
            let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
            try #require(fd >= 0)
            defer { close(fd) }
            try #require(write(fd, ext, 3) == 3)
        }
    }
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.addMaterials([folder])
    try await db.save(folders)
    let items = try await db.scan(.materials).items
    let selected = try #require(items.first { $0.filename == "げんこう-2.wav" })
    let other = try #require(items.first { $0.filename == "げんこう.wav" })
    let lab = try #require(selected.companions.first { $0.role == .lab }?.file)
    _ = try await db.setCompanion(id: selected.id, role: .lab, choice: .selected(lab))
    let request: [TrashTarget] = [.asset(.materials, selected.id)]
    let plan = try await db.prepareTrash(request)
    try #require(plan.canExecute && plan.fileCount == 3)
    #expect(plan.files.allSatisfy { $0.deletingPathExtension().lastPathComponent == "げんこう-2" })
    let text = try #require(plan.files.first { $0.pathExtension == "txt" })
    let held = destination.appendingPathComponent("other.txt")
    try fm.moveItem(at: text, to: held)
    #expect(try await !db.prepareTrash(request).canExecute)
    #expect(try await db.executeTrash(plan, confirmed: true, move: verifyNoMove).outcome == .blocked)
    try fm.moveItem(at: held, to: text)
    _ = try await db.scan(.materials)
    if duplicate {
        let control = try Database(file: tmp.locations.support.appending(path: "Library.sqlite"))
        let alias = selected.file.path.decomposedStringWithCanonicalMapping
        try #require(!alias.utf8.elementsEqual(selected.file.catalogFilePath.utf8))
        _ = try control.query("INSERT INTO assets(area,path) VALUES('materials',?)", [alias]) { _ in () }
        _ = try control.query("INSERT INTO companions SELECT last_insert_rowid(),relations FROM companions WHERE asset=?",
                              [String(selected.id)]) { _ in () }
    }
    let refreshed = try await db.prepareTrash(request)
    let result = try await db.executeTrash(refreshed, confirmed: true) { substituteTrash($0, to: destination) }
    #expect(result.outcome == .completed && result.moved.count == 3)
    #expect(try await db.trashMarkers().count == 3)
    let remaining = try await db.scan(.materials).items
    #expect(remaining.map(\.id) == [other.id])
    #expect(remaining.first?.companions.compactMap(\.file).count == 2)
    for receipt in result.moved.reversed() {
        try fm.moveItem(at: receipt.destination.file, to: receipt.original.file)
        if receipt.original.file.pathExtension == "lab" { _ = try await db.scan(.materials) }
    }
    let restored = try await db.scan(.materials).items
    let relation = try #require(restored.first { $0.id == selected.id }?.companions.first { $0.role == .lab })
    let linked = try #require(relation.file)
    #expect(linked.path == lab.path && relation.choice == .selected(linked) && !relation.needsReview)
    #expect(Set(restored.map(\.id)) == Set(items.map(\.id)))
    #expect(try await db.assets(in: .materials).count == (duplicate ? 3 : 2))
    #expect(restored.first { $0.id == selected.id }?.file.catalogFilePath.utf8.elementsEqual(
        selected.file.path.decomposedStringWithCanonicalMapping.utf8) == true)
    #expect(try await db.trashMarkers().isEmpty)
    #expect(try await db.prepareTrash(request).canExecute)
    let group = try await db.prepareGroupFolder(restored, representative: selected.id, name: "グループ")
    #expect(try await db.moveToGroupFolder(group).isEmpty)
    let grouped = try await db.scan(.materials)
    #expect(grouped.items.count == 2 && grouped.materialGroups.first?.record == group.group)
    #expect(try await db.prepareTrash(request).canExecute)
}

private enum TrashChange: CaseIterable, Sendable { case newCompanion, replace, missing, link, parent, parentLink, disconnect, scope, choice }

@Test("確認後の追加・差し替え・欠落・リンク・親の交換・切断・範囲/関連変更で全件を保留", arguments: TrashChange.allCases)
private func trashChanges(_ change: TrashChange) async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, scope) = try await audioFixture(tmp, companions: change != .newCompanion)
    let plan = try await db.prepareTrash([.asset(.materials, asset.id)])
    try #require(plan.canExecute)
    let body = asset.file
    let dir = body.deletingLastPathComponent()
    let root = dir.deletingLastPathComponent()
    let held = destination.appending(path: "held", directoryHint: .isDirectory)
    switch change {
    case .newCompanion: _ = try tmp.file("materials/level/voice.txt")
    case .replace:
        try Data("replacement".utf8).write(to: body, options: .atomic)
    case .missing: try FileManager.default.removeItem(at: body)
    case .link:
        try FileManager.default.moveItem(at: body, to: destination.appending(path: "held.wav"))
        try FileManager.default.createSymbolicLink(at: body, withDestinationURL: destination.appending(path: "held.wav"))
    case .parent:
        try FileManager.default.moveItem(at: dir, to: held)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        // 原本の inode と内容は同じでも新しい親に置き直した組を拒否する。
        for file in plan.files {
            try FileManager.default.moveItem(at: held.appending(path: file.lastPathComponent), to: file)
        }
    case .parentLink:
        try FileManager.default.moveItem(at: dir, to: held)
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: held)
    case .disconnect: try FileManager.default.moveItem(at: root, to: held)
    case .scope:
        var new = scope
        try new.choose(destination, for: .materials)
        try await db.save(new)
    case .choice:
        _ = try await db.setCompanion(id: asset.id, role: .txt, choice: .excluded)
    }
    let result = try await db.executeTrash(plan, confirmed: true, move: verifyNoMove)
    #expect(result.outcome == .blocked && result.moved.isEmpty && !result.needsRescan)
    #expect(result.files.allSatisfy { $0.status == .unprocessed } && !result.issues.isEmpty)
}

@Test("途中で失敗したら残りを止め、移動済みと失敗・未処理および実移動先を区別")
func trashPartial() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, _) = try await audioFixture(tmp)
    let plan = try await db.prepareTrash([.asset(.materials, asset.id)])
    try #require(plan.canExecute)
    let ledger = try await db.assets(in: .materials)
    let result = try await db.executeTrash(plan, confirmed: true) { file in
        if file.pathExtension == "txt" { return TrashMoveOutcome(destination: nil, error: "synthetic permission denial") }
        return substituteTrash(file, to: destination)
    }
    #expect(result.outcome == .failed && result.needsRescan && result.moved.count == 1)
    #expect(result.files[0].status == .moved(try #require(result.moved.first)))
    #expect(result.files[1].status == .failed(message: "synthetic permission denial", reportedDestination: nil))
    #expect(result.files[2].status == .unprocessed)
    #expect(result.moved[0].destination.matchesCurrent())
    #expect(FileManager.default.fileExists(atPath: plan.files[1].path))
    #expect(FileManager.default.fileExists(atPath: plan.files[2].path))
    #expect(try await db.assets(in: .materials) == ledger)
}

@Test("移動中に別の原本を差し替えた場合、残りを処理しない")
func trashChangedDuringMove() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, _) = try await audioFixture(tmp)
    let plan = try await db.prepareTrash([.asset(.materials, asset.id)])
    try #require(plan.canExecute)
    let last = plan.files[2]
    let result = try await db.executeTrash(plan, confirmed: true) { file in
        guard file.pathExtension == "wav" else { return verifyNoMove(file) }
        let moved = substituteTrash(file, to: destination)
        do { try Data("new".utf8).write(to: last, options: .atomic) }
        catch { Issue.record("fixture change failed") }
        return moved
    }
    #expect(result.outcome == .failed && result.moved.count == 1)
    #expect(result.files[1].status == .unprocessed)
    if case .failed = result.files[2].status {} else { Issue.record("changed file not marked failed") }
    #expect(FileManager.default.fileExists(atPath: plan.files[1].path))
    #expect(try Data(contentsOf: last) == Data("new".utf8))
}

@Test("OS の実移動先が異なる原本なら成功に数えず、移動とエラーが同時に返る場合は実際の受領証を残す")
func trashReceiptValidation() async throws {
    for actualMove in [false,true] {
        let tmp = TestStorage()
        defer { try? tmp.remove() }
        let (db, asset, destination, _) = try await audioFixture(tmp)
        let plan = try await db.prepareTrash([.asset(.materials, asset.id)])
        let result = try await db.executeTrash(plan, confirmed: true) { file in
            guard file.pathExtension == "wav" else { return verifyNoMove(file) }
            if actualMove {
                let moved = substituteTrash(file, to: destination)
                return TrashMoveOutcome(destination: moved.destination, error: "reported error after move")
            }
            return TrashMoveOutcome(destination: destination.appending(path: "marker"), error: nil)
        }
        #expect(result.outcome == .failed)
        #expect(result.moved.count == (actualMove ? 1 : 0))
        #expect(result.files.dropFirst().allSatisfy { $0.status == .unprocessed })
        if actualMove {
            #expect(result.moved.first?.destination.matchesCurrent() == true)
        } else {
            #expect(FileManager.default.fileExists(atPath: asset.file.path))
            if case .failed = result.files[0].status {} else { Issue.record("false move accepted") }
        }
    }
}

@Test("撮影 XML の曖昧な共有・明示指定・別の組の明示解除と非選択テイクの保護")
func trashSharedXML() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let a = try tmp.file("footage/A001.mp4")
    _ = try tmp.file("footage/A001M01.mp4")
    _ = try tmp.file("footage/A001M01.XML")
    var scope = LibraryFolders()
    try scope.choose(a.deletingLastPathComponent(), for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let scan = try await db.scan(.footage, analyzeFootage: false)
    let first = try #require(scan.items.first { $0.file.lastPathComponent == "A001.mp4" })
    let other = try #require(scan.items.first { $0.file.lastPathComponent == "A001M01.mp4" })
    let target = TrashTarget.asset(.footage, first.id)
    #expect(try await db.prepareTrash([target]).canExecute == false)
    let xml = try #require(first.companions.first?.candidates.first)
    _ = try await db.setCompanion(id: first.id, in: .footage, role: .xml, choice: .selected(xml))
    let shared = try await db.prepareTrash([target])
    #expect(!shared.canExecute && shared.sharing.contains { $0.file == xml && $0.includesUnselected })
    _ = try await db.setCompanion(id: other.id, in: .footage, role: .xml, choice: .excluded)
    let plan = try await db.prepareTrash([target])
    #expect(plan.canExecute && plan.files == [first.file, xml])
    #expect(!plan.files.contains(other.file))
}

@Test("作品の版・作品全体・共通付属の重複と他作品共有、素材と保管先を対象に含めない")
func trashWorkScopes() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("works/readme.txt").deletingLastPathComponent()
    let video = folder.appending(path: "main.mov"), drt = folder.appending(path: "main.drt")
    let short = folder.appending(path: "short.mov"), shortDRT = folder.appending(path: "short.drt")
    let other = folder.appending(path: "other.mov")
    let cover = try canonical(tmp.file("extras/cover.png")), subtitle = try canonical(tmp.file("extras/subtitle.srt"))
    let project = try canonical(tmp.file("extras/project.drp"))
    let source = try tmp.file("materials/source.wav")
    try await makeMovie(video, vertical: false)
    try await makeMovie(short, vertical: true)
    try await makeMovie(other, vertical: false)
    try archiveFixture(drt)
    try archiveFixture(shortDRT)
    var scope = LibraryFolders()
    try scope.choose(folder, for: .works)
    try scope.choose(source.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    _ = try await db.detectExports {}
    let scan = try await db.scan(.works)
    let main = try #require(scan.items.first { $0.file.lastPathComponent == video.lastPathComponent })
    let vertical = try #require(scan.items.first { $0.file.lastPathComponent == short.lastPathComponent })
    // 別版として選ぶため、既存の独立作品を作る前に登録する別 fixture を用いる。
    #expect(main.work != nil && vertical.work != nil)
    let third = folder.appending(path: "inserted.mov"), thirdDRT = folder.appending(path: "inserted-other.drt")
    try await makeMovie(third, vertical: true)
    try archiveFixture(thirdDRT)
    let version = try await db.saveVersion(work: main.id, video: third, name: "short", drt: thirdDRT)
    var info = WorkInfo(video: main.file)
    info.cover = cover
    info.subtitles = [subtitle]
    info.related = [cover] // 同じ原本が共通項目に重複しても移動は1回。
    info.project = project.path
    try await db.saveWork(video: main.file, info: info, editing: main.id)
    let asset = try #require(try await db.scan(.materials).items.first)
    try await db.editUsage(main.id, action: .use(asset.id))
    let one = try await db.prepareTrash([.version(work: main.id, version: version)])
    #expect(one.canExecute && one.files.map(\.lastPathComponent) == [third,thirdDRT].map(\.lastPathComponent))
    let whole = try await db.prepareTrash([.work(main.id)])
    #expect(whole.canExecute && whole.fileCount == 6 && whole.groups.count == 3)
    #expect(whole.files.map(\.lastPathComponent) == [video,drt,third,thirdDRT,cover,subtitle].map(\.lastPathComponent))
    #expect(!whole.files.contains(project) && !whole.files.contains(asset.file))
    var shared = WorkInfo(video: other)
    shared.related = [subtitle]
    let otherID = try await db.saveWork(video: other, info: shared)
    let conflict = try await db.prepareTrash([.work(main.id)])
    #expect(!conflict.canExecute && conflict.sharing.contains { $0.file == subtitle && $0.includesUnselected })
    let combined = try await db.prepareTrash([.work(main.id), .work(otherID), .version(work: main.id, version: version)])
    #expect(combined.canExecute && combined.fileCount == 7)
    #expect(combined.files.filter { $0 == subtitle }.count == 1)
    #expect(combined.sharing.contains { $0.file == subtitle && !$0.includesUnselected })
    info.related.append(asset.file)
    try await db.saveWork(video: main.file, info: info, editing: main.id)
    let materialConflict = try await db.prepareTrash([.work(main.id), .work(otherID)])
    #expect(!materialConflict.canExecute && materialConflict.sharing.contains { $0.file == asset.file && $0.includesUnselected })
    info.related.removeLast()
    info.related.append(project)
    try await db.saveWork(video: main.file, info: info, editing: main.id)
    let projectConflict = try await db.prepareTrash([.work(main.id), .work(otherID)])
    #expect(!projectConflict.canExecute && projectConflict.sharing.contains { $0.file == project && $0.includesUnselected })
}

@Test("アクセス不能・通常ファイル以外・未登録動画の曖昧な DRT・別台帳の確認を拒否")
func trashBoundaries() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, scope) = try await audioFixture(tmp)
    let plan = try await db.prepareTrash([.asset(.materials, asset.id)])
    let second = try Catalog(locations: tmp.locations)
    #expect(try await second.executeTrash(plan, confirmed: true, move: verifyNoMove).outcome == .blocked)
    let dir = asset.file.deletingLastPathComponent()
    if geteuid() != 0 {
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: dir.path)
        let denied = try await db.prepareTrash([.asset(.materials, asset.id)])
        #expect(!denied.canExecute)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
    }
    let hard = destination.appending(path: "hard.wav")
    try FileManager.default.linkItem(at: asset.file, to: hard)
    let linked = try await db.prepareTrash([.asset(.materials, asset.id)])
    #expect(!linked.canExecute && linked.issues.contains { $0.file == asset.file })
    try FileManager.default.removeItem(at: hard)
    let held = destination.appending(path: "held.wav")
    try FileManager.default.moveItem(at: asset.file, to: held)
    try FileManager.default.createDirectory(at: asset.file, withIntermediateDirectories: false)
    #expect(try await db.prepareTrash([.asset(.materials, asset.id)]).canExecute == false)
    let candidate = try tmp.file("works/candidate.mov")
    let drt = try tmp.file("works/candidate.drt")
    var next = scope
    try next.choose(candidate.deletingLastPathComponent(), for: .works)
    try await db.save(next)
    let found = try #require(try await db.scan(.works).items.first)
    #expect(found.work == nil)
    #expect(try await db.prepareTrash([.candidate(found.id)]).canExecute == false)
    try FileManager.default.removeItem(at: drt)
    let ready = try await db.prepareTrash([.candidate(found.id)])
    #expect(ready.canExecute && ready.files == [found.file])
}

@Test("移動中の候補追加は未処理の移動を止め、既に移した分だけ記録する")
func trashNewCompanionDuringMove() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, _) = try await audioFixture(tmp)
    _ = try tmp.file("materials/other.wav")
    let other = try #require(try await db.scan(.materials).items.first { $0.id != asset.id })
    let plan = try await db.prepareTrash([.asset(.materials, asset.id), .asset(.materials, other.id)])
    try #require(plan.canExecute)
    let new = other.file.deletingPathExtension().appendingPathExtension("lab")
    let result = try await db.executeTrash(plan, confirmed: true) { file in
        guard file == asset.file else { return verifyNoMove(file) }
        let outcome = substituteTrash(file, to: destination)
        do { try Data("new candidate".utf8).write(to: new) } catch { Issue.record("fixture add failed") }
        return outcome
    }
    #expect(result.outcome == .failed && result.moved.count == 1)
    #expect(result.files.dropFirst().allSatisfy { $0.status == .unprocessed })
    #expect(FileManager.default.fileExists(atPath: new.path))
}

@Test("台帳のファイルを作品共通の関連ファイルに指定してもゴミ箱へ入れない")
func trashProtectsLedger() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let video = try tmp.file("work.mov")
    let db = try Catalog(locations: tmp.locations)
    let internalFile = try canonical(db.locations.support.appending(path: "Library.sqlite"))
    var work = WorkInfo(video: video)
    work.related = [internalFile]
    let id = try await db.saveWork(video: video, info: work)
    let plan = try await db.prepareTrash([.work(id)])
    #expect(!plan.canExecute && plan.issues.contains { $0.file == internalFile })
    #expect(try await db.executeTrash(plan, confirmed: true, move: verifyNoMove).outcome == .blocked)
}

@Test("移動済みの実体が確認できれば元の場所が別原本で占有されても受領証を保持して停止")
func trashReplacementReceipt() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, _) = try await audioFixture(tmp)
    let plan = try await db.prepareTrash([.asset(.materials, asset.id)])
    try #require(plan.canExecute)
    let result = try await db.executeTrash(plan, confirmed: true) { file in
        guard file == asset.file else { return verifyNoMove(file) }
        let moved = substituteTrash(file, to: destination)
        do { try Data("new original path occupant".utf8).write(to: file) }
        catch { Issue.record("fixture replacement failed") }
        return moved
    }
    #expect(result.outcome == .failed)
    #expect(result.files.dropFirst().allSatisfy { $0.status == .unprocessed })
    #expect(try Data(contentsOf: asset.file) == Data("new original path occupant".utf8))
    #expect(result.moved.count == 1)
    #expect(result.moved.first?.destination.matchesCurrent() == true)
}

@Test("作品共通付属の別名リンクを他の組の共有として検出しリンクそのものも移動しない")
func trashAliasOwnership() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, _) = try await audioFixture(tmp)
    let video = try tmp.file("works/work.mov")
    let alias = destination.appending(path: "alias.wav")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: asset.file)
    var work = WorkInfo(video: video)
    work.related = [alias]
    let id = try await db.saveWork(video: video, info: work)
    let p = try await db.prepareTrash([.asset(.materials, asset.id)])
    #expect(!p.canExecute && p.sharing.contains { $0.file == asset.file && $0.includesUnselected })
    let both = try await db.prepareTrash([.work(id), .asset(.materials, asset.id)])
    #expect(!both.canExecute && both.issues.contains { $0.file == alias })
    #expect(try await db.executeTrash(p, confirmed: true, move: verifyNoMove).outcome == .blocked)
}

@Test("以前登録した本体の親がリンクに変わった後も現在の実体を他作品の共有として検出")
func trashRegisteredBodyAlias() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let first = try canonical(tmp.file("original/first.mov"))
    let second = try canonical(tmp.file("second/second.mov"))
    let db = try Catalog(locations: tmp.locations)
    _ = try await db.saveWork(video: first, info: WorkInfo(video: first))
    let relocated = first.deletingLastPathComponent().deletingLastPathComponent().appending(path: "relocated", directoryHint: .isDirectory)
    try FileManager.default.moveItem(at: first.deletingLastPathComponent(), to: relocated)
    try FileManager.default.createSymbolicLink(at: first.deletingLastPathComponent(), withDestinationURL: relocated)
    let actual = try canonical(relocated.appending(path: "first.mov"))
    var info = WorkInfo(video: second)
    info.related = [actual]
    let id = try await db.saveWork(video: second, info: info)
    let p = try await db.prepareTrash([.work(id)])
    #expect(!p.canExecute)
    #expect(p.sharing.contains { $0.file == actual && $0.includesUnselected })
}

@Test("登録済みの参照が権限不足で実体照合できない場合は共有がないと推定しない")
func trashUnknownOwnership() async throws {
    guard geteuid() != 0 else { return }
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, _) = try await audioFixture(tmp)
    let video = try tmp.file("works/work.mov")
    let locked = destination.appending(path: "locked", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: false)
    let alias = locked.appending(path: "alias.wav")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: asset.file)
    var work = WorkInfo(video: video)
    work.related = [alias]
    _ = try await db.saveWork(video: video, info: work)
    try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
    defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
    let plan = try await db.prepareTrash([.asset(.materials, asset.id)])
    #expect(!plan.canExecute && plan.issues.contains { $0.file == alias })
    #expect(try await db.executeTrash(plan, confirmed: true, move: verifyNoMove).outcome == .blocked)
}

@Test("大小文字区別の実ファイルでは異なる原本を同一の帰属とみなさない")
func trashCaseSensitiveOwnership() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    guard let rootPath = ProcessInfo.processInfo.environment["SOZAI_CASE_SENSITIVE_TEST_ROOT"] else { return }
    let root = URL(fileURLWithPath: rootPath, isDirectory: true).appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: root) }
    let lower = root.appending(path: "body.mov"), upper = root.appending(path: "body.MOV")
    let other = root.appending(path: "work.mov")
    try Data("one".utf8).write(to: lower)
    try #require(!FileManager.default.fileExists(atPath: upper.path))
    try Data("different".utf8).write(to: upper)
    try Data("work".utf8).write(to: other)
    let first = try canonical(lower), separate = try canonical(upper), video = try canonical(other)
    let db = try Catalog(locations: tmp.locations)
    _ = try await db.saveWork(video: first, info: WorkInfo(video: first))
    var info = WorkInfo(video: video)
    info.related = [separate]
    let id = try await db.saveWork(video: video, info: info)
    let plan = try await db.prepareTrash([.work(id)])
    #expect(plan.canExecute && plan.files == [video, separate] && plan.sharing.isEmpty)
    #expect(try TrashFileIdentity.read(first).sameOriginal(as: TrashFileIdentity.read(separate)) == false)
}

@Test("途中で選択外の登録済み参照が残りの原本を指すリンクに変化したら移動を止める")
func trashAliasAppearsDuringMove() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, asset, destination, _) = try await audioFixture(tmp)
    let otherFile = try tmp.file("materials/other.wav")
    let alias = try canonical(tmp.file("other/reference.wav"))
    let workVideo = try tmp.file("works/work.mov")
    var info = WorkInfo(video: workVideo)
    info.related = [alias]
    _ = try await db.saveWork(video: workVideo, info: info)
    let other = try #require(try await db.scan(.materials).items.first { $0.file.lastPathComponent == otherFile.lastPathComponent })
    let plan = try await db.prepareTrash([.asset(.materials, asset.id), .asset(.materials, other.id)])
    try #require(plan.canExecute)
    let result = try await db.executeTrash(plan, confirmed: true) { file in
        guard file == asset.file else { return verifyNoMove(file) }
        let moved = substituteTrash(file, to: destination)
        do {
            try FileManager.default.removeItem(at: alias)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: other.file)
        } catch { Issue.record("fixture alias change failed") }
        return moved
    }
    #expect(result.outcome == .failed && result.moved.count == 1)
    #expect(result.files.dropFirst().allSatisfy { $0.status == .unprocessed })
    #expect(result.issues.contains { $0.file == other.file })
    #expect(FileManager.default.fileExists(atPath: other.file.path))
}
