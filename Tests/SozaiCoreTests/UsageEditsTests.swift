import Foundation
@testable import SozaiCore
import Testing

@Test("過去作のBGMを版ごとに追加・訂正・取り消し、相互参照と保存した検索を更新する")
func manualLinks() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let song = try tmp.file("素材/雨.wav")
    let other = try tmp.file("素材/風.wav")
    let a = try tmp.file("完成/春.mov")
    let b = try tmp.file("完成/秋.mov")
    let c = try tmp.file("完成/秋短編.mov")
    var folders = LibraryFolders()
    try folders.choose(song.deletingLastPathComponent(), for: .materials)
    try folders.choose(a.deletingLastPathComponent(), for: .works)
    try await db.save(folders)
    let first = try await db.saveWork(video: a, info: WorkInfo(video: a))
    let second = try await db.saveWork(video: b, info: WorkInfo(video: b))
    let short = try await db.saveVersion(work: second, video: c, name: "短編", drt: nil)
    let rain = try await db.register(song, in: .materials), wind = try await db.register(other, in: .materials)
    var book = SearchBook(), query = LibraryQuery()
    query.usage = .recent
    let key = try book.save(query, name: "最近の音源", in: .materials)
    let saved = try #require(book.entry(key)?.query)
    #expect(try await saved.results(in: db.scan(.materials).items).isEmpty)
    try await db.editUsage(first, action: .use(rain))
    try await db.editUsage(short, action: .use(rain))
    await #expect(throws: WorkError.duplicate) { try await db.editUsage(first, action: .use(rain)) }
    let links = try await saved.results(in: db.scan(.materials).items)
    try #require(links.map(\.id) == [rain])
    #expect(Set(links[0].appearances.map(\.id)) == [first, short])
    query.expression = "work:秋 count:>=2 is:used"
    #expect(query.results(in: links).map(\.id) == [rain])
    let before = try await db.versionList()
    #expect(before.first { $0.id == second }?.history.used.isEmpty == true)
    let edit = try #require(before.first { $0.id == first }?.history.used.first)
    try await db.editUsage(first, replacing: edit.id, action: .use(wind))
    var list = try await db.scan(.materials).items
    #expect(list.filter(UsageFilter.used.matches).count == 2)
    #expect(list.first { $0.id == wind }?.appearances.first?.work == first)
    try await db.editUsage(first, replacing: edit.id, action: .reset)
    list = try await db.scan(.materials).items
    #expect(list.filter(UsageFilter.unused.matches).map(\.id) == [wind])
    #expect(list.first { $0.id == rain }?.appearances.map(\.id) == [short])
    try await db.editUsage(second, action: .use(rain))
    query.expression = "work:秋 count:1"
    #expect(try await query.results(in: db.scan(.materials).items).map(\.id) == [rain])
}

@Test("候補を確定・除外、名前だけの補足を保存し、再出力・再起動でも手動の変更を保持")
func manualOverrides() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let source = try tmp.file("素材/草原.png")
    let video = try tmp.file("完成/手順.txt").deletingLastPathComponent().appending(path: "空.mov")
    let drt = video.deletingPathExtension().appendingPathExtension("drt")
    let path = try actualPath(source)
    let clip = clipFixture(path, 0, 6, state: 99)
    let unknown = clipFixture("/素材候補/空.wav", 0, 6, kind: "Audio")
    var folders = LibraryFolders()
    try folders.choose(source.deletingLastPathComponent(), for: .materials)
    try folders.choose(video.deletingLastPathComponent(), for: .works)
    try await db.save(folders)
    let visible = try await db.scan(.materials)
    for round in 0...1 {
        if round == 1 { try FileManager.default.removeItem(at: video) }
        try await makeMovie(video, vertical: false, frames: 6)
        try archiveFixture(drt, xml: sequenceFixture(trackFixture(String(repeating: clip, count: round == 0 ? 1 : 3)), audio: trackFixture(unknown)))
        let detected = try await db.detectExports {}
        let id = try #require(detected.changed.first)
        try await db.refreshUsage()
        if round == 0 {
            let report = try #require(try await db.versionList().first?.history)
            #expect(report.pending.count == 2 && report.used.isEmpty)
            let asset = try #require(report.pending.first { $0.path == path }?.asset)
            try await db.editUsage(id, replacing: path, action: .use(asset))
            try await db.editUsage(id, replacing: "/素材候補/空.wav", action: .exclude)
            try await db.editUsage(id, action: .named("合成済みモデル"))
        }
    }
    let restored = try Catalog(locations: tmp.locations)
    let version = try #require(try await restored.versionList().first)
    #expect(version.history.pending.isEmpty)
    #expect(version.history.used.first { $0.path == path }?.count == 3)
    let updated = try await restored.addingAppearances(visible)
    #expect(visible.items.filter(UsageFilter.used.matches).isEmpty)
    #expect(updated.items.filter(UsageFilter.used.matches).first?.appearances.first?.id == version.id)
    #expect(Set(version.history.used.map(\.name)) == ["草原.png", "合成済みモデル"])
    try await restored.editUsage(version.id, replacing: "/素材候補/空.wav", action: .reset)
    #expect(try await restored.versionList().first?.history.pending.count == 1)
}
