import AppKit
@testable import SozaiCore
import Testing

@Test("作品数と各版を保持し、選択中の版だけ動画・DRT を一覧順に渡す")
@MainActor
func workVersionTransfer() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("works/readme.txt").deletingLastPathComponent()
    let video = folder.appending(path: "main.mov"), drt = folder.appending(path: "main.drt")
    let short = folder.appending(path: "short.mov"), shortDRT = folder.appending(path: "short.drt")
    let past = folder.appending(path: "past.mov")
    let reusable = try tmp.file("materials/parts.drt")
    let attached = try tmp.file("works/common.srt")
    let cover = try tmp.file("works/cover.png")
    let extra = try tmp.file("works/other.txt")
    _ = try tmp.file("works/unattached.drt")
    try await makeMovie(video, vertical: false)
    try await makeMovie(short, vertical: true)
    try await makeMovie(past, vertical: false)
    try archiveFixture(drt)
    var scope = LibraryFolders()
    try scope.choose(folder, for: .works)
    try scope.choose(reusable.deletingLastPathComponent(), for: .materials)
    let catalog = try Catalog(locations: tmp.locations)
    try await catalog.save(scope)
    let first = try #require(try await catalog.detectExports {}.changed.first)
    var info = WorkInfo(video: video)
    info.cover = cover
    info.subtitles = [attached]
    info.related = [extra]
    info.project = "synthetic.drp"
    let registered = try #require(try await catalog.scan(.works).items.first { $0.id == first })
    try await catalog.saveWork(video: registered.file, info: info, editing: first)
    let shortID = try await catalog.saveVersion(work: first, video: short, name: "short", drt: nil)
    let pastID = try await catalog.saveWork(video: past, info: WorkInfo(video: past))
    try archiveFixture(shortDRT)
    #expect(try await catalog.detectExports {}.changed == [shortID])
    let scan = try await catalog.scan(.works)
    #expect(scan.items.count == 2)
    let work = try #require(scan.items.first { $0.id == first })
    let old = try #require(scan.items.first { $0.id == pastID })
    let main = try #require(work.versions.first { $0.id == first })
    let vertical = try #require(work.versions.first { $0.id == shortID })
    #expect(work.versions.count == 2 && work.workFileGroups.count == 2)
    #expect(old.workFileGroups.first?.label == "動画のみ")
    #expect(work.workFileGroups.allSatisfy { $0.label == "DRT" })
    let chosen = [old, work]
    for version in [main, vertical] {
        let original: (Asset) -> URL = { $0.id == first ? version.video : $0.file }
        let plan = TransferPlan(targets: chosen, original: original)
        #expect(plan.bodies == [old.file, version.video])
        let expected = [old.file, version.video, try #require(version.drt)]
        #expect(plan.files == expected && plan.canInclude)
        #expect(plan.verifiedFiles(targets: chosen, context: nil, folders: scope, workContext: scan.workTransferContext, original: original) == expected)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(board.writeObjects(OriginalFiles.writers(for: plan.files)))
        #expect(board.pasteboardItems?.map { $0.string(forType: .fileURL) } == expected.map { Optional($0.absoluteString) })
        #expect(TransferPlan.verifiedWorkDRT(asset: work, video: version.video, file: expected[2],
                                               context: scan.workTransferContext, folders: scope) == [expected[2]])
        #expect(TransferPlan(targets: [work,work], original: original).files == Array(expected.dropFirst()))
    }
    #expect(TransferPlan.verifiedWorkDRT(asset: work, video: main.video, file: try #require(vertical.drt),
                                           context: scan.workTransferContext, folders: scope).isEmpty)
    #expect(!TransferPlan(targets: [old], original: \.file).canInclude)
}

@Test("既存の自動検出受領証と同名候補を共通照合し、新規競合・片側再出力・欠落では全件保留")
@MainActor
func workTransferReview() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("works/readme.txt").deletingLastPathComponent()
    let video = folder.appending(path: "main.mov"), drt = folder.appending(path: "main.drt")
    try await makeMovie(video, vertical: false)
    try archiveFixture(drt)
    var scope = LibraryFolders()
    try scope.choose(folder, for: .works)
    let catalog = try Catalog(locations: tmp.locations)
    try await catalog.save(scope)
    let id = try #require(try await catalog.detectExports {}.changed.first)
    let first = try await catalog.scan(.works)
    let asset = try #require(first.items.first)
    let selected = try #require(asset.versions.first)
    let plan = TransferPlan(targets: [asset], original: \.file)
    func verified() -> [URL] {
        plan.verifiedFiles(targets: [asset], context: nil, folders: scope, workContext: first.workTransferContext, original: \.file)
    }
    #expect(verified().count == 2)
    let duplicate = folder.appending(path: "main.mp4")
    try FileManager.default.copyItem(at: video, to: duplicate)
    #expect(verified().isEmpty)
    let conflict = try await catalog.scan(.works)
    #expect(conflict.items.allSatisfy { $0.workFileGroups.first?.relation.needsReview == true })
    #expect(try await catalog.detectExports {}.conflicts.count == 1)
    try FileManager.default.removeItem(at: duplicate)
    #expect(verified().count == 2)
    try archiveFixture(drt, xml: "<Sm2SequenceContainer>changed</Sm2SequenceContainer>")
    #expect(verified().isEmpty)
    #expect(TransferPlan.verifiedWorkDRT(asset: asset, video: selected.video, file: try #require(selected.drt),
                                          context: first.workTransferContext, folders: scope).isEmpty)
    #expect(try await catalog.scan(.works).items.first?.workFileGroups.first?.label == "要確認")
    #expect(try await catalog.detectExports {}.conflicts.count == 1)
    try FileManager.default.removeItem(at: video)
    try await makeMovie(video, vertical: true)
    #expect(try await catalog.detectExports {}.changed == [id])
    let refreshed = try await catalog.scan(.works)
    #expect(refreshed.items.first?.workFileGroups.first?.label == "DRT")
    try FileManager.default.removeItem(at: drt)
    let missing = try await catalog.scan(.works)
    #expect(missing.items.first?.workFileGroups.first?.label == "要確認")
    #expect(missing.items.first?.versions.first?.drt == selected.drt)
}

@Test("別名の手動選択・関連解除・版の履歴と投稿記録を保持し、選択済み組だけを渡す")
@MainActor
func manuallySelectedWorkTransfer() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("works/readme.txt").deletingLastPathComponent()
    let video = folder.appending(path: "main.mov"), auto = folder.appending(path: "main.drt")
    let manual = folder.appending(path: "chosen.drt")
    try await makeMovie(video, vertical: false)
    try archiveFixture(auto)
    try archiveFixture(manual)
    var scope = LibraryFolders()
    try scope.choose(folder, for: .works)
    let catalog = try Catalog(locations: tmp.locations)
    try await catalog.save(scope)
    let id = try #require(try await catalog.detectExports {}.changed.first)
    let first = try #require(try await catalog.scan(.works).items.first)
    try await catalog.editUsage(id, action: .named("synthetic usage"))
    let post = try await catalog.savePost(checkOf(catalog, id, .x), date: "2026-02-14",
                                          url: "https://example.invalid/video", credits: "synthetic")
    let before = try await catalog.versionList().first?.history.edits
    try await catalog.saveVersion(work: id, video: first.file, name: "manual", drt: manual, editing: id)
    let selected = try await catalog.scan(.works)
    let item = try #require(selected.items.first)
    let plan = TransferPlan(targets: [item], original: \.file)
    #expect(plan.canInclude && plan.files.map(\.lastPathComponent) == [video, manual].map(\.lastPathComponent))
    #expect(plan.verifiedFiles(targets: [item], context: nil, folders: scope, workContext: selected.workTransferContext, original: \.file) == plan.files)
    #expect(try await catalog.versionList().first?.history.edits == before)
    #expect(try await catalog.posts(version: id, platform: .x) == [post])
    try await catalog.saveVersion(work: id, video: item.file, name: "excluded", drt: nil, editing: id)
    #expect(try await catalog.detectExports {}.changed.isEmpty)
    let removed = try await catalog.scan(.works)
    #expect(removed.items.first?.workFileGroups.first?.label == "動画のみ")
    #expect(removed.items.first?.versions.first?.drt == nil)
    #expect(try await catalog.versionList().first?.history.edits == before)
    #expect(try await catalog.posts(version: id, platform: .x) == [post])
    #expect(FileManager.default.fileExists(atPath: manual.path) && FileManager.default.fileExists(atPath: auto.path))
}
