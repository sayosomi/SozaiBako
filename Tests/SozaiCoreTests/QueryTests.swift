import Foundation
import SQLite3
import SozaiCore
import Testing

@Test("日本語の部分一致、拡張子と種類、空白区切り、星の組み合わせ")
func queries() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try tmp.file("素材/風の音 ビル.wav")
    let b = try tmp.file("素材/風の音.PNG")
    let id = try await db.register(a, in: .materials)
    let second = try await db.register(b, in: .materials)
    try await db.toggleFavorite(id: second)
    let rows = try await db.assets(in: .materials)
    var query = LibraryQuery()
    query.text = "の音　ビル 音声"
    #expect(query.results(in: rows).map(\.id) == [id])
    query.text = "ヒル"
    #expect(query.results(in: rows).isEmpty)
    query.text = "の音.png"
    #expect(query.results(in: rows).map(\.id) == [second])
    query.text = "風"
    query.type = .audio
    #expect(query.results(in: rows).map(\.id) == [id])
    query.favoritesOnly = true
    #expect(query.results(in: rows).isEmpty)
    query.type = nil
    #expect(query.results(in: rows).map(\.id) == [second])
    #expect(LibraryQuery().results(in: rows) == rows)
}

@Test("既存の台帳から移行してもIDとメモを保ち、再起動後もお気に入りが残る")
func starMigration() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    try FileManager.default.createDirectory(at: tmp.locations.support, withIntermediateDirectories: true)
    let dbURL = tmp.locations.support.appending(path: "Library.sqlite")
    var connection: OpaquePointer?
    let opened = sqlite3_open(dbURL.path, &connection)
    try #require(opened == SQLITE_OK)
    let code = sqlite3_exec(connection, """
        CREATE TABLE assets(id INTEGER PRIMARY KEY, area TEXT NOT NULL, path TEXT NOT NULL UNIQUE,
                            source TEXT NOT NULL DEFAULT '', note TEXT NOT NULL DEFAULT '');
        INSERT INTO assets VALUES(123,'materials','/example/sound.wav','出典','メモ');
        PRAGMA user_version=1;
        """, nil, nil, nil)
    sqlite3_close(connection)
    try #require(code == SQLITE_OK)
    do {
        let db = try Catalog(locations: tmp.locations)
        let before = try await db.assets(in: .materials)
        #expect(before.first?.favorite == false)
        let marked = try await db.toggleFavorite(id: 123)
        #expect(marked)
    }
    let again = try Catalog(locations: tmp.locations)
    let rows = try await again.assets(in: .materials)
    let row = try #require(rows.first)
    #expect(row.id == 123 && row.source == "出典" && row.note == "メモ" && row.favorite)
    let removed = try await again.toggleFavorite(id: 123)
    #expect(!removed)
    let after = try await again.assets(in: .materials)
    #expect(after.first?.favorite == false)
    await #expect(throws: CatalogError.unknownRecord) { try await again.toggleFavorite(id: 999) }
}

@Test("左パネルの集計は保存済み検索の上書きや削除、一覧の入れ替えに追従する")
func sidebarCounts() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let id = try await db.register(tmp.file("風の音 1.wav"), in: .materials)
    try await db.register(tmp.file("風の音 2.wav"), in: .materials)
    try await db.register(tmp.file("森.png"), in: .materials)
    var book = SearchBook()
    var query = LibraryQuery()
    query.text = "風 ＷＡＶ"
    let key = try book.save(query, name: "音", in: .materials)
    var counts = SidebarCounts(try await db.assets(in: .materials))
    func count(_ item: SideItem) -> Int { counts.count(item, book: book) }
    #expect(count(.all) == 3)
    #expect(count(.favorites) == 0)
    #expect(count(.kind(.image)) == 1)
    #expect(count(.saved(key)) == 2)
    #expect(count(.saved(key)) == 2)
    query.text = "風 １"
    try book.save(query, name: "音", in: .materials, replacing: key)
    #expect(count(.saved(key)) == 1)
    try await db.toggleFavorite(id: id)
    counts = SidebarCounts(try await db.assets(in: .materials))
    #expect(count(.favorites) == 1)
    book.delete(key)
    #expect(count(.saved(key)) == 0)
    counts = SidebarCounts([])
    #expect(count(.favorites) == 0)
    #expect(count(.all) == 0)
}
