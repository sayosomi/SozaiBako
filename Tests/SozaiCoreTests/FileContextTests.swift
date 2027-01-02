import Foundation
@testable import SozaiCore
import Testing

private func contextCanonical(_ file: URL) throws -> URL {
    let path = try file.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath
    return URL(fileURLWithPath: path ?? file.resolvingSymlinksInPath().path, isDirectory: file.hasDirectoryPath)
}

@Test("右クリックは表示中の選択順と選択外の1件を区別し、本体だけを対象にする")
func bodyContextVisibleSelection() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let wave = try tmp.file("materials/voice.wav")
    try writeTestSound(wave, frames: 160)
    let txt = try tmp.file("materials/voice.txt")
    try Data("セリフ".utf8).write(to: txt)
    _ = try tmp.file("materials/voice.lab")
    _ = try tmp.file("materials/a.png")
    _ = try tmp.file("materials/b.png")
    _ = try tmp.file("materials/hidden.png")
    var folders = LibraryFolders()
    try folders.choose(wave.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let items = try await db.scan(.materials).items
    let voice = try #require(items.first { $0.file.lastPathComponent == "voice.wav" })
    let a = try #require(items.first { $0.file.lastPathComponent == "a.png" })
    let b = try #require(items.first { $0.file.lastPathComponent == "b.png" })
    let hidden = try #require(items.first { $0.file.lastPathComponent == "hidden.png" })
    var selection = AssetSelection()
    selection.setMultiple(true, in: items)
    selection.selectGroup([voice, hidden, a])
    let visible = [a,b,voice]
    let selected = try #require(BodyFileContext(library: .materials, row: voice.id, selection: selection, visible: visible))
    #expect(selected.files == [a.file,voice.file])
    #expect(selected.title == "2 件の本体")
    #expect(selected.actions == FileContextAction.fileActions + [.details,.editInfo,.trash])
    #expect(selected.currentTargets(library: .materials, selection: selection, visible: visible, activeVersions: [:]) == [a,voice])
    let footer = try #require(BodyFileContext(library: .materials, selection: selection, visible: visible))
    #expect(footer.entries == selected.entries && footer.actions == selected.actions)
    let outside = try #require(BodyFileContext(library: .materials, row: b.id, selection: selection, visible: visible))
    #expect(outside.files == [b.file] && outside.title == "b.png")
    #expect(outside.actions == FileContextAction.fileActions + [.details,.editInfo,.trash])
    #expect(selection.items(in: visible) == [a,voice], "メニューを開くだけでは選択を変更しない")
    var adopted = selection
    adopted.selectGroup([b])
    let commonTrash = try #require(TrashSelection(library: .materials, selection: adopted, visible: visible))
    #expect(commonTrash.targets == [.asset(.materials,b.id)])
    #expect(BodyFileContext(library: .materials, row: hidden.id, selection: selection, visible: visible) == nil)
    #expect(selected.currentTargets(library: .materials, selection: selection, visible: [a,b], activeVersions: [:]) == nil)
    selection.selectGroup([voice])
    let audio = try #require(BodyFileContext(library: .materials, selection: selection, visible: visible))
    #expect(audio.files == [voice.file])
    #expect(audio.actions == FileContextAction.fileActions + [.details,.editInfo,.editCompanions,.copySpeech,.trash])
    // 同じ1件でも複数モードの要約では関連編集欄が出ない。明示した単体の詳細だけ通常モードへ。
    for action in [FileContextAction.details, .editCompanions] {
        let individual = try #require(audio.adoptedSelection(for: action, selection: selection,
                                                          visible: visible, activeVersions: [:]))
        #expect(!individual.multiple && individual.items(in: visible) == [voice])
    }
    let openingSelection = try #require(audio.adoptedSelection(for: .openDefault, selection: selection,
                                                               visible: visible, activeVersions: [:]))
    #expect(openingSelection.multiple)
    var outsideSelection = selection
    outsideSelection.selectGroup([a,b])
    let outsideVoice = try #require(BodyFileContext(library: .materials, row: voice.id,
                                                   selection: outsideSelection, visible: visible))
    let related = try #require(outsideVoice.adoptedSelection(for: .editCompanions, selection: outsideSelection,
                                                             visible: visible, activeVersions: [:]))
    #expect(!related.multiple && related.items(in: visible) == [voice])
    #expect(outsideSelection.multiple && outsideSelection.items(in: visible) == [a,b])
    let group = try #require(BodyFileContext(library: .materials, selection: outsideSelection, visible: visible))
    let groupDetails = try #require(group.adoptedSelection(for: .details, selection: outsideSelection,
                                                            visible: visible, activeVersions: [:]))
    #expect(groupDetails.multiple && groupDetails.items(in: visible) == [a,b])
    selection.remove(voice.id, in: visible)
    #expect(BodyFileContext(library: .materials, selection: selection, visible: visible) == nil)
    let audioFromEmpty = try #require(BodyFileContext(library: .materials, row: voice.id, selection: selection, visible: visible))
    #expect(audioFromEmpty.files == [voice.file])
    let confirmed = try #require(voice.companions.first { $0.role == .txt }?.file)
    let detail = try #require(DetailFileContext(item: voice, activeVersion: nil, file: confirmed, kind: .confirmed(.txt)))
    #expect(detail.file == confirmed && detail.actions == FileContextAction.fileActions)
    #expect(detail.matches(item: voice, activeVersion: nil))
    #expect(DetailFileContext(item: voice, activeVersion: nil, file: a.file, kind: .confirmed(.txt)) == nil)
    #expect(!detail.matches(item: a, activeVersion: nil))
}

@Test("撮影 XML の候補・確定と作品の選択中の版を公開するが付属を本体一覧に混ぜない")
func contextFootageAndWorkVersions() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let footage = try tmp.file("footage/seed").deletingLastPathComponent()
    let video = footage.appending(path: "A001.mp4")
    try await makeMovie(video, vertical: false)
    _ = try tmp.file("footage/A001M01.XML")
    _ = try tmp.file("footage/A001.XML")
    let works = try tmp.file("works/seed").deletingLastPathComponent()
    let first = works.appending(path: "main.mov"), short = works.appending(path: "short.mov")
    try await makeMovie(first, vertical: false)
    try await makeMovie(short, vertical: true)
    let drt = works.appending(path: "short.drt")
    try archiveFixture(drt)
    let cover = try contextCanonical(tmp.file("common/cover.png"))
    var folders = LibraryFolders()
    try folders.choose(footage, for: .footage)
    try folders.choose(works, for: .works)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let take = try #require(try await db.scan(.footage).items.first)
    let relation = try #require(take.companions.first)
    #expect(relation.needsReview)
    let candidate = try #require(relation.candidates.first)
    let detail = try #require(DetailFileContext(item: take, activeVersion: nil, file: candidate, kind: .candidate(.xml)))
    #expect(detail.actions == FileContextAction.fileActions && detail.file == candidate)
    #expect(DetailFileContext(item: take, activeVersion: nil, file: candidate, kind: .confirmed(.xml)) == nil)
    let currentTake = try #require(try await db.setCompanion(id: take.id, in: .footage, role: .xml, choice: .selected(candidate)).items.first)
    #expect(!detail.matches(item: currentTake, activeVersion: nil))
    #expect(DetailFileContext(item: currentTake, activeVersion: nil, file: candidate, kind: .confirmed(.xml)) != nil)
    var footageMultiple = AssetSelection()
    footageMultiple.setMultiple(true, in: [currentTake])
    let footageMenu = try #require(BodyFileContext(library: .footage, selection: footageMultiple, visible: [currentTake]))
    let footageEdit = try #require(footageMenu.adoptedSelection(for: .editCompanions, selection: footageMultiple,
                                                               visible: [currentTake], activeVersions: [:]))
    #expect(!footageEdit.multiple && footageEdit.items(in: [currentTake]) == [currentTake])
    var info = WorkInfo(video: first); info.cover = cover
    let workID = try await db.saveWork(video: first, info: info)
    let versionID = try await db.saveVersion(work: workID, video: short, name: "短尺", drt: drt)
    let work = try #require(try await db.scan(.works).items.first { $0.id == workID })
    let selection = AssetSelection()
    let active = [workID:versionID]
    let request = try #require(BodyFileContext(library: .works, selection: selection, visible: [work], activeVersions: active))
    let version = try #require(work.versions.first { $0.id == versionID })
    #expect(request.files == [version.video])
    #expect(request.entries.first?.version == versionID)
    #expect(request.actions.contains(.editCompanions) && request.actions.contains(.editInfo))
    #expect(!request.actions.contains(.copySpeech))
    #expect(request.currentTargets(library: .works, selection: selection, visible: [work], activeVersions: [workID:workID]) == nil)
    var multipleWork = selection
    multipleWork.setMultiple(true, in: [work])
    let multiRequest = try #require(BodyFileContext(library: .works, selection: multipleWork,
                                                  visible: [work], activeVersions: active))
    let individualWork = try #require(multiRequest.adoptedSelection(for: .editCompanions, selection: multipleWork,
                                                                     visible: [work], activeVersions: active))
    #expect(!individualWork.multiple && individualWork.items(in: [work]) == [work])
    let after = try #require(BodyFileContext(library: .works, selection: individualWork,
                                            visible: [work], activeVersions: active))
    #expect(after.entries == multiRequest.entries && after.entries.first?.version == versionID)
    #expect(multiRequest.adoptedSelection(for: .editCompanions, selection: multipleWork,
                                         visible: [work], activeVersions: [workID:workID]) == nil)
    let confirmedDRT = try #require(version.drt)
    let attachment = try #require(DetailFileContext(item: work, activeVersion: versionID, file: confirmedDRT, kind: .confirmed(.drt)))
    #expect(attachment.actions == FileContextAction.fileActions && attachment.file == confirmedDRT)
    #expect(!attachment.matches(item: work, activeVersion: workID))
    #expect(DetailFileContext(item: work, activeVersion: versionID, file: cover, kind: .workAttachment) != nil)
    var pending = work
    pending.workTrashPending = [cover]
    #expect(DetailFileContext(item: pending, activeVersion: versionID, file: cover, kind: .workAttachment) == nil)
}

@MainActor
private final class FakeFileOpeningWorkspace: FileOpeningWorkspace {
    var defaults: [URL:URL] = [:]
    var choices: [URL:[URL]] = [:]
    var failures = Set<URL>()
    var onOpen: ((URL) -> Void)?
    var revealed: [[URL]] = []
    var opened: [(file: URL, app: URL)] = []

    func defaultApplication(for file: URL) -> URL? { defaults[file] }
    func applications(for file: URL) -> [URL] { choices[file] ?? [] }
    func reveal(_ files: [URL]) { revealed.append(files) }
    func open(_ file: URL, in application: URL) async throws {
        opened.append((file,application))
        onOpen?(file)
        if failures.contains(file) { throw CocoaError(.fileReadUnknown) }
    }
}

@MainActor
@Test("Finderと既定アプリは正確な本体だけを開き、欠落・別原本・未対応・起動失敗を区別")
func fileOpeningPartialResults() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let a = try contextCanonical(tmp.file("a.png")), b = try contextCanonical(tmp.file("b.wav"))
    let c = try contextCanonical(tmp.file("c.mov")), d = try contextCanonical(tmp.file("d.txt"))
    let missing = try contextCanonical(tmp.file("missing.png"))
    let noApp = try contextCanonical(tmp.file("noapp.lab"))
    let off = try contextCanonical(tmp.file("offline.png"))
    let opening = FileOpeningPlan(files: [a,b,c,d,missing,noApp,off,a], unavailable: [off])
    try FileManager.default.moveItem(at: c, to: c.deletingLastPathComponent().appending(path: "held.mov"))
    try Data("original".utf8).write(to: c)
    try FileManager.default.removeItem(at: missing)
    let workspace = FakeFileOpeningWorkspace()
    let imageApp = URL(fileURLWithPath: "/synthetic/Image.app"), soundApp = URL(fileURLWithPath: "/synthetic/Sound.app")
    let textApp = URL(fileURLWithPath: "/synthetic/Text.app")
    workspace.defaults = [a:imageApp,b:soundApp,d:textApp,c:soundApp,missing:imageApp,off:imageApp]
    workspace.failures = [d]
    let finder = await opening.perform(.finder, using: workspace)
    #expect(workspace.revealed == [[a,b,d,noApp]])
    #expect(finder.succeeded == 4 && finder.failures.map(\.file) == [c,missing,off])
    let opened = await opening.perform(.defaultApplication, using: workspace)
    #expect(opened.succeeded == 2)
    #expect(workspace.opened.map(\.file) == [a,b,d])
    #expect(workspace.opened.map(\.app) == [imageApp,soundApp,textApp])
    #expect(opened.failures.map(\.file) == [c,d,missing,noApp,off])
    #expect(opened.failures.first { $0.file == noApp }?.error?.contains("対応する") == true)
}

@MainActor
@Test("別アプリを選ぶ操作は全対象に共通する候補のみ、消えたアプリは既定アプリへ代用しない")
func fileOpeningApplicationChoice() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let txt = try contextCanonical(tmp.file("a.txt")), lab = try contextCanonical(tmp.file("a.lab"))
    let plan = FileOpeningPlan(files: [txt,lab])
    let workspace = FakeFileOpeningWorkspace()
    let text = URL(fileURLWithPath: "/synthetic/Text.app")
    let other = URL(fileURLWithPath: "/synthetic/Other.app")
    let editor = URL(fileURLWithPath: "/synthetic/Editor.app")
    workspace.choices = [txt:[text,editor],lab:[text,other]]
    workspace.defaults = [txt:editor,lab:other]
    #expect(plan.applications(using: workspace) == [text])
    #expect(workspace.opened.isEmpty && workspace.revealed.isEmpty, "候補の表示・キャンセルは起動しない")
    workspace.choices[lab] = [other]
    let result = await plan.perform(.application(text), using: workspace)
    #expect(result.succeeded == 1 && result.failures.map(\.file) == [lab])
    #expect(workspace.opened.map(\.file) == [txt] && workspace.opened.map(\.app) == [text])
    #expect(workspace.defaults == [txt:editor,lab:other])
}

@MainActor
@Test("同じ実ファイルでも別の親リンクからの開き方は拒否する")
func fileOpeningAliasSafety() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let original = try contextCanonical(tmp.file("original/a.txt"))
    let link = original.deletingLastPathComponent().deletingLastPathComponent().appending(path: "link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: original.deletingLastPathComponent())
    let alias = link.appending(path: "a.txt")
    let plan = FileOpeningPlan(files: [alias])
    let workspace = FakeFileOpeningWorkspace()
    #expect(plan.unavailable == [alias])
    #expect(await plan.perform(.finder, using: workspace).succeeded == 0)
    #expect(workspace.revealed.isEmpty)
}

@MainActor
@Test("先に開いたアプリから残りの原本を置き換えられても新しい原本に起動を流用しない")
func fileOpeningChangeDuringBatch() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let first = try contextCanonical(tmp.file("first.txt"))
    let second = try contextCanonical(tmp.file("second.txt"))
    let plan = FileOpeningPlan(files: [first, second])
    let app = URL(fileURLWithPath: "/synthetic/Editor.app")
    let workspace = FakeFileOpeningWorkspace()
    workspace.defaults = [first:app, second:app]
    workspace.onOpen = { file in
        guard file == first else { return }
        do {
            try FileManager.default.moveItem(at: second, to: second.deletingLastPathComponent().appending(path: "held.txt"))
            try Data("original".utf8).write(to: second)
        } catch { Issue.record("fixture replacement failed") }
    }
    let report = await plan.perform(.defaultApplication, using: workspace)
    #expect(report.succeeded == 1 && report.failures.map(\.file) == [second])
    #expect(workspace.opened.map(\.file) == [first])
}

@MainActor
@Test("Finder ではグループ全体だけをフォルダで示し、一部一致のときは素材で示す")
func groupFolderFinder() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    _ = try tmp.file("materials/空/a.png")
    _ = try tmp.file("materials/空/b.png")
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(tmp.root.appending(path: "materials"), for: .materials)
    try await db.save(folders)
    let group = try #require(try await db.scan(.materials).materialGroups.first)
    let files = group.members.map(\.file)
    let workspace = FakeFileOpeningWorkspace()
    _ = await FileOpeningPlan(files: files, collapsedGroup: group).perform(.finder, using: workspace)
    _ = await FileOpeningPlan(files: [files[0]], collapsedGroup: group).perform(.finder, using: workspace)
    _ = await FileOpeningPlan(files: files).perform(.finder, using: workspace)
    #expect(workspace.revealed == [[files[0].deletingLastPathComponent()], [files[0]], files])
}
