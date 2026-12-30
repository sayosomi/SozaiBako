import Foundation
import SozaiCore
import Testing

@Test("初回と既存台帳を除外し、直近の取り込みだけを表示。通知を閉じて再起動しても検索できる")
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
    #expect(later.items.filter(InboxFilter.latest.matches).count == 2)
    _ = try tmp.file("素材/海.mov")
    let second = try await again.scan(.materials)
    try await again.deferIntake(notification)
    #expect(try await again.scan(.materials).items == second.items)
    var counts = SidebarCounts(second.items)
    #expect(counts.count(.inbox(.latest), book: SearchBook()) == 1)
    var query = LibraryQuery()
    query.inbox = .latest
    query.type = .video
    #expect(query.results(in: second.items).map(\.displayName) == ["海"])
    #expect(try JSONDecoder().decode(LibraryQuery.self, from: JSONEncoder().encode(query)) == query)
    let away = tmp.root.appending(path: "一時切断")
    try FileManager.default.moveItem(at: root, to: away)
    #expect(try await again.scan(.materials).items.filter(InboxFilter.latest.matches).count == 1)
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
    #expect(batch.items.first?.arrival?.latest == true)
    try folders.choose(two, for: .materials)
    try await db.save(folders)
    #expect(try await db.scan(.materials).items.first?.arrival == nil)
    try folders.choose(one, for: .materials)
    try await db.save(folders)
    #expect(try await db.scan(.materials).items == batch.items)
}

@Test("旧版のサイドバーと保存済み検索を読み込み、廃止した条件だけに修正を案内する")
func savedIntakeSettings() throws {
    let decoder = JSONDecoder()
    let layoutData = #"""
    {"order":[{"library":{}},[{"favorites":{}},{"inbox":{"_0":"登録待ち"}},{"inbox":{"_0":"今回の取り込み"}},{"all":{}}]],
     "groups":[],"hidden":[{"inbox":{"_0":"登録待ち"}},{"inbox":{"_0":"今回の取り込み"}}]}
    """#
    let layout = try decoder.decode(SidebarLayout.self, from: Data(layoutData.utf8))
    let rows: [SideItem] = [.all, .inbox(.latest), .favorites]
    #expect(layout.arranged(rows) == [.favorites, .all])
    #expect(layout.arranged(rows, visibleOnly: false) == [.favorites, .inbox(.latest), .all])
    let data = #"""
    {"entries":[
      {"id":"00000000-0000-0000-0000-000000000001","library":"materials","name":"旧条件",
       "query":{"text":"","favoritesOnly":false,"missingSource":false,"inbox":"登録待ち","expression":"is:pending type:image"}},
      {"id":"00000000-0000-0000-0000-000000000002","library":"materials","name":"新着の絵",
       "query":{"text":"","favoritesOnly":false,"missingSource":true,"inbox":"今回の取り込み","type":"image"}}
    ]}
    """#
    let book = try decoder.decode(SearchBook.self, from: Data(data.utf8))
    let old = book.entries[0].query
    #expect(old.problem?.contains("廃止") == true && old.expression == "is:pending type:image")
    let recent = book.entries[1].query
    #expect(recent.problem == nil && recent.inbox == .latest && recent.type == .image && recent.missingSource)
    #expect(try decoder.decode(SearchBook.self, from: JSONEncoder().encode(book)) == book)
    var query = LibraryQuery()
    query.expression = "is:"
    let options = query.completions { SearchTags([]) }.map(\.label)
    #expect(options.contains("is:latest") && !options.contains("is:pending"))
    query.expression = #""is:pending""#
    #expect(query.problem == nil)
}
