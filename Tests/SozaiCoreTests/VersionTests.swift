import Foundation
import SozaiCore
import Testing

@Test("横版と縦版を1作品にまとめ、他の同名の動画は候補に残す")
func versionsOfWork() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let horizontal = try tmp.file("完成/横/説明.txt").deletingLastPathComponent().appending(path: "散歩.mov")
    let vertical = try tmp.file("完成/縦/説明.txt").deletingLastPathComponent().appending(path: "散歩.mov")
    try await makeMovie(horizontal, vertical: false)
    try await makeMovie(vertical, vertical: true)
    _ = try tmp.file("完成/他/散歩.mov")
    let drt = try tmp.file("完成/縦/散歩.drt")
    let parts = try tmp.file("素材/パーツ.drt")
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(horizontal.deletingLastPathComponent().deletingLastPathComponent(), for: .works)
    try folders.choose(parts.deletingLastPathComponent(), for: .materials)
    try await db.save(folders)
    let info = WorkInfo(video: horizontal)
    let work = try await db.saveWork(video: horizontal, info: info)
    let key = try await db.saveVersion(work: work, video: vertical, name: "短編", drt: drt)
    await #expect(throws: WorkError.duplicate) { try await db.saveWork(video: vertical, info: info) }
    await #expect(throws: WorkError.duplicate) {
        try await db.saveVersion(work: work, video: vertical, name: "再追加", drt: nil)
    }
    let second = try Catalog(locations: tmp.locations)
    let list = try await second.scan(.works).items
    #expect(list.count == 2)
    let registered = LibraryQuery().results(in: list)
    try #require(registered.count == 1)
    let variants = registered[0].versions
    try #require(variants.count == 2)
    #expect(variants.map(\.id) == [work, key])
    #expect(variants.map(\.name) == ["完成版", "短編"])
    #expect(variants[0].drt == nil && variants[1].drt?.lastPathComponent == "散歩.drt")
    #expect(registered[0].work?.hasProject == false)
    let wide = try await VideoInfo.read(variants[0].video), tall = try await VideoInfo.read(variants[1].video)
    #expect(wide.width == 320 && wide.height == 160 && tall.width == 160 && tall.height == 320)
    #expect(wide.seconds == 0.25 && tall.seconds == 0.25)
    await #expect(throws: VersionError.invalidTimeline) {
        try await second.saveVersion(work: work, video: variants[0].video, name: "無効", drt: parts, editing: work)
    }
    await #expect(throws: VersionError.duplicateTimeline) {
        try await second.saveVersion(work: work, video: variants[0].video, name: "無効", drt: drt, editing: work)
    }
    let unchanged = try await second.versionList()
    #expect(unchanged == variants)
    var edited = info
    edited.project = drt.path
    await #expect(throws: WorkError.invalidProject) {
        try await second.saveWork(video: variants[0].video, info: edited, editing: work)
    }
    edited.project = "編集用プロジェクト.drp"
    try await second.saveWork(video: variants[0].video, info: edited, editing: work)
    let after = try await second.scan(.works).items
    #expect(after.first { $0.id == work }?.work?.hasProject == true)
    #expect(after.first { $0.id == work }?.versions == variants)

    // 後からフォルダ設定を変更しても、完成版と再利用用を混ぜない。
    let reusable = try tmp.file("完成/縦/使い回し.drt")
    try folders.choose(vertical.deletingLastPathComponent(), for: .materials)
    try await second.save(folders)
    let partsList = try await second.scan(.materials)
    #expect(partsList.items.map(\.file.lastPathComponent) == [reusable.lastPathComponent])
    #expect(try await second.versionList() == variants)
}
