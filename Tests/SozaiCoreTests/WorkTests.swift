import Foundation
import SozaiCore
import Testing

@Test("動画だけの過去作と同名の別作品を分け、後から関連ファイルを更新できる")
func pastWorks() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let a = try tmp.file("完成/A/過去作.mov")
    let b = try tmp.file("完成/B/過去作.mov")
    let folder = a.deletingLastPathComponent().deletingLastPathComponent()
    var folders = LibraryFolders()
    try folders.choose(folder, for: .works)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let candidates = try await db.scan(.works).items
    var q = LibraryQuery()
    #expect(q.results(in: candidates).isEmpty)
    q.workFilter = .candidates
    #expect(q.results(in: candidates).count == 2)
    var info = WorkInfo(video: a)
    let id = try await db.saveWork(video: a, info: info)
    let one = try await db.scan(.works).items
    #expect(q.results(in: one).count == 1)
    let first = try #require(LibraryQuery().results(in: one).first)
    #expect(first.work?.name == "過去作" && first.work?.hasProject == false)
    let another = try await db.saveWork(video: b, info: WorkInfo(video: b))
    #expect(another != id)
    await #expect(throws: WorkError.duplicate) { try await db.saveWork(video: a, info: WorkInfo(video: a)) }
    info.name = "春の散歩"
    info.memo = "公園で撮影"
    info.cover = try tmp.file("表紙.png")
    info.subtitles = [try tmp.file("字幕.srt")]
    info.related = [try tmp.file("台本.txt")]
    info.project = "編集データ置き場"
    try await db.saveWork(video: first.file, info: info, editing: id)
    let reopened = try Catalog(locations: tmp.locations)
    let rows = try await reopened.scan(.works).items
    #expect(rows.first { $0.id == id }?.work == info)
    q.workFilter = .noProject
    #expect(q.results(in: rows).map(\.id) == [another])
    q.workFilter = nil
    q.text = "春 公園"
    #expect(q.results(in: rows).map(\.id) == [id])
    #expect(try Data(contentsOf: a) == Data("original".utf8))
    try FileManager.default.moveItem(at: folder, to: tmp.root.appending(path: "外出"))
    let offline = try await reopened.scan(.works)
    #expect(offline.items.count == 2 && offline.state == .unavailable)
    #expect(q.results(in: offline.items).first?.work == info)
}

@Test("フォルダ未設定でも手動登録を保持し、素材や撮影映像を作品として付け替えない")
func manualWork() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let video = try tmp.file("手元/完成.mp4")
    let material = try tmp.file("素材/別.mov")
    let take = try tmp.file("撮影/録画.mov")
    let db = try Catalog(locations: tmp.locations)
    let id = try await db.saveWork(video: video, info: WorkInfo(video: video))
    let rows = try await db.scan(.works).items
    #expect(rows.map(\.id) == [id])
    try await db.register(material, in: .materials)
    var folders = LibraryFolders()
    try folders.choose(take.deletingLastPathComponent(), for: .footage)
    try await db.save(folders)
    for file in [material, take] {
        await #expect(throws: WorkError.otherLibrary) { try await db.saveWork(video: file, info: WorkInfo(video: file)) }
    }
    let text = try tmp.file("README.txt")
    await #expect(throws: WorkError.notVideo) { try await db.saveWork(video: text, info: WorkInfo(video: text)) }
    let confirmed = try await db.scan(.works).items
    #expect(confirmed.map(\.id) == [id])
}
