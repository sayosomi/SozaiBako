import Foundation
@testable import SozaiCore
import Testing

func actualPath(_ file: URL) throws -> String {
    try #require(file.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
}

@Test("直接読み込んだ素材と撮影テイクを照合し、同名や重複を区別。再出力と失敗は対象版だけに反映")
func usageByVersion() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let dir = try tmp.file("作品/記録.txt").deletingLastPathComponent()
    let video = dir.appending(path: "本編.mov")
    try await makeMovie(video, vertical: false, frames: 6)
    let drt = dir.appending(path: "本編.drt")
    let other = dir.appending(path: "縦版.mov")
    try await makeMovie(other, vertical: true, frames: 6)
    let part = try tmp.file("素材/曲.wav")
    let take = try tmp.file("素材/撮影/001.mov")
    let similar = try tmp.file("外/曲.wav")
    let first = try actualPath(part), second = try actualPath(take), external = try actualPath(similar)
    var folders = LibraryFolders()
    try folders.choose(dir, for: .works)
    try folders.choose(part.deletingLastPathComponent(), for: .materials)
    try folders.choose(take.deletingLastPathComponent(), for: .footage)
    try await db.save(folders)
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    let short = try await db.saveVersion(work: work, video: other, name: "縦版", drt: nil)
    let song = clipFixture(first, 0, 6, kind: "Audio")
    let outside = clipFixture(external, 0, 6, kind: "Audio")
    let footage = trackFixture(clipFixture(second, 0, 6))
    try archiveFixture(drt, xml: sequenceFixture(footage, audio: trackFixture(song + song + outside)))
    try archiveFixture(dir.appending(path: "縦版.drt"), xml: sequenceFixture(footage))
    let changes = try await db.detectExports {}
    #expect(Set(changes.changed) == [work, short])
    try await db.refreshUsage()
    let original = try await db.versionList()
    try #require(original.count == 2)
    let report = original[0].history
    let info = try await VideoInfo.read(video)
    #expect(abs(info.frames - 6) < 0.1)
    #expect(report.automatic.map(\.reason).compactMap { $0 } == ["登録フォルダ内に一致する原本なし"])
    #expect(report.used.count == 2)
    #expect(report.used.first { $0.library == .materials }?.count == 2)
    #expect(report.used.first { $0.library == .footage }?.path == second)
    #expect(report.pending.map(\.path) == [external])
    #expect(report.pending.first?.asset == nil)
    #expect(original[1].history.used.map(\.path) == [second])
    let assets = try await db.assets(in: .materials)
    #expect(assets.map(\.file.path) == [first])
    try FileManager.default.removeItem(at: take)
    try await db.saveVersion(work: work, video: original[0].video, name: original[0].name,
                             drt: original[0].drt, editing: work)
    try await db.refreshUsage()
    #expect(try await db.versionList() == original)
    try Data("bad".utf8).write(to: drt, options: .atomic)
    _ = try await db.detectExports {}
    try await db.refreshUsage()
    var current = try await db.versionList()
    #expect(current[0].history.warning != nil && current[0].history.used == report.used)
    try FileManager.default.removeItem(at: video)
    try await makeMovie(video, vertical: false, frames: 6)
    try archiveFixture(drt, xml: "<Unknown/>")
    _ = try await db.detectExports {}
    try await db.refreshUsage()
    current = try await db.versionList()
    #expect(current[0].history.warning != nil && current[0].history.used == report.used)
    try FileManager.default.removeItem(at: video)
    try await makeMovie(video, vertical: false, frames: 6)
    try archiveFixture(drt, xml: sequenceFixture(trackFixture(""), audio: trackFixture(song)))
    _ = try await db.detectExports {}
    try await db.refreshUsage()
    let next = try Catalog(locations: tmp.locations)
    current = try await next.versionList()
    #expect(current[0].history.warning == nil)
    #expect(current[0].history.used.map(\.path) == [first])
    #expect(current[0].history.used.first?.count == 1)
    #expect(current[1] == original[1])
}

@Test("初回に読めなかったタイムラインを外すと履歴未登録に戻る")
func removeUnreadableFirstTimeline() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let dir = try tmp.file("作品/説明.txt").deletingLastPathComponent()
    let video = dir.appending(path: "話.mov")
    try await makeMovie(video, vertical: false)
    let drt = try tmp.file("作品/話.drt")
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    let item = try #require(try await db.versionList().first)
    try await db.saveVersion(work: work, video: item.video, name: item.name, drt: drt, editing: work)
    try await db.refreshUsage()
    #expect(try await db.versionList().first?.history.warning != nil)
    try await db.saveVersion(work: work, video: item.video, name: item.name, drt: nil, editing: work)
    try await db.refreshUsage()
    #expect(try await db.versionList().first?.history == item.history)
}
