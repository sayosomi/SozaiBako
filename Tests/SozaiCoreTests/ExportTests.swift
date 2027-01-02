import Foundation
@testable import SozaiCore
import Testing

func archiveFixture(_ url: URL, xml: String = "<Sm2SequenceContainer/>") throws {
    let root = url.deletingLastPathComponent().appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: root.appending(path: "SeqContainer"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let member = "SeqContainer/fixture.xml"
    try Data(xml.utf8).write(to: root.appending(path: member))
    let pool = "MediaPool/Master/MpFolder.xml"
    let poolFile = root.appending(path: pool)
    try FileManager.default.createDirectory(at: poolFile.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("<Sm2MpFolder><Sm2MpVideoClip DbId='fixture'/><Sm2MpAudioClip DbId='sound'/></Sm2MpFolder>".utf8).write(to: poolFile)
    let job = Process()
    job.currentDirectoryURL = root
    job.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
    job.arguments = ["-q", "test.zip", member, pool]
    try job.run()
    job.waitUntilExit()
    try #require(job.terminationStatus == 0)
    try Data(contentsOf: root.appending(path: "test.zip")).write(to: url, options: .atomic)
}

private func setup(_ tmp: TestStorage) async throws -> (Catalog, URL, URL) {
    let dir = try tmp.file("作品/説明.txt").deletingLastPathComponent()
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(dir, for: .works)
    try await db.save(folders)
    let actual = try URL(fileURLWithPath: #require(folders.paths[.works]), isDirectory: true)
    return (db, actual.appending(path: "初夏 01.mov"), actual.appending(path: "初夏 01.drt"))
}

@Test("動画先行・DRT先行、終了中の追加と再起動後の再検出", arguments: [true, false])
func bothOrders(_ videoFirst: Bool) async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, video, drt) = try await setup(tmp)
    if videoFirst { try await makeMovie(video, vertical: true) } else { try archiveFixture(drt) }
    #expect(try await db.detectExports {}.changed.isEmpty)
    #expect(try await db.versionList().isEmpty)
    if !videoFirst { try await makeMovie(video, vertical: true) } else { try archiveFixture(drt) }
    let next = try Catalog(locations: tmp.locations)
    let first = try await next.detectExports {}
    let id = try #require(first.changed.first)
    let work = try #require(try await next.scan(.works).items.first)
    #expect(work.work?.name == "初夏 01")
    #expect(work.versions.first?.drt?.path == drt.path)
    #expect(try await db.detectExports {}.changed.isEmpty)
    #expect(try await db.versionList().map(\.id) == [id])
    try await db.saveVersion(work: id, video: work.file, name: "解除", drt: nil, editing: id)
    #expect(try await db.detectExports {}.changed.isEmpty)
    #expect(try await db.versionList().first?.drt == nil)
}

@Test("書き込み途中、壊れたタイムライン、キャンセル、同名の複数候補で確定しない")
func unstableExports() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, video, drt) = try await setup(tmp)
    try await makeMovie(video, vertical: false)
    try Data("unreadable".utf8).write(to: drt)
    let invalid = try await db.detectExports {}
    #expect(invalid.incomplete.count == 1)
    let changed = try await db.detectExports { try archiveFixture(drt) }
    #expect(changed.retry)
    await #expect(throws: CancellationError.self) {
        try await db.detectExports { throw CancellationError() }
    }
    let other = video.deletingPathExtension().appendingPathExtension("mp4")
    let collision = try await db.detectExports { try FileManager.default.copyItem(at: video, to: other) }
    #expect(collision.retry)
    #expect(try await db.detectExports {}.conflicts.count == 1)
    #expect(try await db.versionList().isEmpty)
}

@Test("既存作品の別版へ紐付け、片側の差し替えは保留、再出力は同じ版だけ更新")
func replacePair() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, video, drt) = try await setup(tmp)
    let original = try tmp.file("作品/本編.mov")
    let work = try await db.saveWork(video: original, info: WorkInfo(video: original))
    try await makeMovie(video, vertical: true)
    let version = try await db.saveVersion(work: work, video: video, name: "縦版", drt: nil)
    try archiveFixture(drt)
    #expect(try await db.detectExports {}.changed == [version])
    let linked = try await db.versionList()
    #expect(linked.count == 2 && linked.last?.work == work && linked.last?.name == "縦版")
    #expect(linked.first?.drt == nil)
    #expect(linked.last?.drt?.path == drt.path)
    let first = try await db.exportRecord(version)
    try archiveFixture(drt, xml: "<Sm2SequenceContainer>2</Sm2SequenceContainer>")
    #expect(try await db.detectExports {}.conflicts.count == 1)
    #expect(try await db.exportRecord(version) == first)
    try FileManager.default.removeItem(at: video)
    try await makeMovie(video, vertical: false)
    #expect(try await db.detectExports {}.changed == [version])
    #expect(try await db.exportRecord(version) != first)
    #expect(try await db.versionList() == linked)
}

@Test("版名の編集途中に自動登録した DRT を保ち、同名の別形式は手動で選ぶまで保留")
func choosingAfterAutomaticLink() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, video, drt) = try await setup(tmp)
    try await makeMovie(video, vertical: false)
    let id = try await db.saveWork(video: video, info: WorkInfo(video: video))
    let editing = try #require(try await db.versionList().first)
    try archiveFixture(drt)
    #expect(try await db.detectExports {}.changed == [id])
    try await db.saveVersion(work: id, video: editing.video, name: "改題", drt: editing.drt,
                             editing: id, preserveTimeline: true)
    let renamed = try #require(try await db.versionList().first)
    #expect(renamed.drt?.path == drt.path && renamed.name == "改題")
    try FileManager.default.copyItem(at: video, to: video.deletingPathExtension().appendingPathExtension("mp4"))
    #expect(try await db.detectExports {}.conflicts.count == 1)
    try await db.saveVersion(work: id, video: renamed.video, name: renamed.name, drt: drt, editing: id)
    #expect(try await db.detectExports {}.conflicts.isEmpty)
    try archiveFixture(drt, xml: "<Sm2SequenceContainer>3</Sm2SequenceContainer>")
    #expect(try await db.detectExports {}.conflicts.count == 1)
    #expect(try await db.versionList() == [renamed])
}
