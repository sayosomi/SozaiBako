import Foundation
import SozaiCore
import Testing

@Test("初回と既存台帳を除外し、取込回ごとの新着と登録待ちを分離。後回しと再起動で残る")
func newAssetsOnly() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let old = try tmp.file("素材/旧.jpg")
    _ = try tmp.file("素材/録画/01.mov")
    let db = try Catalog(locations: tmp.locations)
    _ = try await db.register(old, in: .materials)
    var folders = LibraryFolders()
    let root = old.deletingLastPathComponent()
    try folders.choose(root, for: .materials)
    try folders.choose(root.appending(path: "録画"), for: .footage)
    try await db.save(folders)
    let baseline = try await db.scan(.materials)
    #expect(baseline.items.count == 1)
    #expect(baseline.items[0].arrival == nil)
    _ = try tmp.file("素材/新.png")
    _ = try tmp.file("素材/音.wav")
    _ = try tmp.file("素材/録画/02.mov")
    let first = try await db.scan(.materials)
    let news = first.items.filter { $0.arrival?.notify == true }
    #expect(news.count == 2)
    let notification = try #require(news.first?.arrival)
    #expect(try await db.scan(.materials).items == first.items)
    #expect(try await db.scan(.footage, analyzeFootage: false).items.allSatisfy { $0.arrival == nil })
    try await db.deferIntake(notification)
    let again = try Catalog(locations: tmp.locations)
    let later = try await again.scan(.materials)
    let notices = later.items.filter { $0.arrival?.notify == true }
    #expect(notices.isEmpty)
    #expect(later.items.filter(InboxFilter.pending.matches).count == 2)
    _ = try tmp.file("素材/海.mov")
    let second = try await again.scan(.materials)
    try await again.deferIntake(notification)
    #expect(try await again.scan(.materials).items == second.items)
    var counts = SidebarCounts(second.items)
    #expect(counts.count(.inbox(.pending), book: SearchBook()) == 3)
    #expect(counts.count(.inbox(.latest), book: SearchBook()) == 1)
    var query = LibraryQuery()
    query.inbox = .pending
    query.type = .image
    #expect(query.results(in: second.items).map(\.displayName) == ["新"])
    #expect(try JSONDecoder().decode(LibraryQuery.self, from: JSONEncoder().encode(query)) == query)
    let away = tmp.root.appending(path: "一時切断")
    try FileManager.default.moveItem(at: root, to: away)
    #expect(try await again.scan(.materials).items.filter(InboxFilter.pending.matches).count == 3)
    try FileManager.default.moveItem(at: away, to: root)
    #expect(try await again.scan(.materials).items == second.items)
}

@Test("空のフォルダでも最初の取り込みを検出する。登録先変更で履歴が混ざらない")
func inboxRoots() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let one = try tmp.file("素材/説明.txt").deletingLastPathComponent()
    let two = try tmp.file("別/見本.jpg").deletingLastPathComponent()
    var folders = LibraryFolders()
    try folders.choose(one, for: .materials)
    try await db.save(folders)
    #expect(try await db.scan(.materials).items.isEmpty)
    let path = try tmp.file("素材/新規.drt")
    _ = try await db.register(path, in: .materials)
    let batch = try await db.scan(.materials)
    #expect(batch.items.first?.arrival?.pending == true)
    try folders.choose(two, for: .materials)
    try await db.save(folders)
    #expect(try await db.scan(.materials).items.first?.arrival == nil)
    try folders.choose(one, for: .materials)
    try await db.save(folders)
    #expect(try await db.scan(.materials).items == batch.items)
}
