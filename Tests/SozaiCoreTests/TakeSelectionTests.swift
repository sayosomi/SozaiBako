import AppKit
@testable import SozaiCore
import Testing

@Test("NGとお気に入りを別々に保持し、長さと印で検索して再起動時にも復元する")
func takeMarks() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("撮影/不明.mov").deletingLastPathComponent()
    try await makeMovie(folder.appending(path: "01.mov"), vertical: true)
    try await makeMovie(folder.appending(path: "02.mov"), vertical: false)
    var folders = LibraryFolders()
    try folders.choose(folder, for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let items = try await db.scan(.footage).items
    let known = items.filter { $0.take?.duration != nil }
    try #require(known.count == 2)
    try await db.toggleFavorite(id: known[0].id)
    try await db.toggleRejected(id: known[1].id)
    let other = try await db.register(tmp.file("素材/動画.mov"), in: .materials)
    await #expect(throws: CatalogError.unknownRecord) { try await db.toggleRejected(id: other) }
    let reopened = try Catalog(locations: tmp.locations)
    let updated = try await reopened.scan(.footage).items
    #expect(TakeSummary(updated).unknown == 1)
    var q = LibraryQuery()
    q.takeMark = .blank
    #expect(q.results(in: updated).map(\.file.lastPathComponent) == ["不明.mov"])
    q.shorterThan = 15
    q.takeMark = .excludingRejected
    var book = SearchBook()
    let id = try book.save(q, name: "短い候補", in: .footage)
    let saved = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    let matches = try #require(saved.entry(id)).query.results(in: updated)
    #expect(matches.map(\.id) == [known[0].id])
    #expect(matches.first?.favorite == true)
    q.takeMark = .rejected
    #expect(q.results(in: updated).map(\.id) == [known[1].id])
    let unmarked = try await reopened.toggleRejected(id: known[1].id)
    #expect(!unmarked)
    let revised = try await reopened.scan(.footage).items
    #expect(q.results(in: revised).isEmpty)
}

@Test("グループ選択の合計・個別解除・再選択とキャンセル後の元動画URLを確認する")
@MainActor
func takeFiles() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("記録/説明.txt").deletingLastPathComponent()
    for name in ["01.mov", "02.mov", "03.mov"] {
        try await makeMovie(folder.appending(path: name), vertical: false)
    }
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(folder, for: .footage)
    try await db.save(folders)
    let rows = try await db.scan(.footage).items
    try #require(rows.count == 3)
    var selection = AssetSelection()
    selection.selectGroup(rows)
    #expect(TakeSummary(selection.items(in: rows)).duration == 0.75)
    selection.select(rows[1].id, in: rows, toggle: true)
    let pick = TakeSummary(selection.items(in: rows))
    #expect(pick.count == 2 && pick.duration == 0.5 && pick.unknown == 0)
    let files = selection.files(from: nil, in: rows)
    #expect(files == [rows[0].file, rows[2].file])
    let writers = OriginalFiles.writers(for: files)
    #expect(writers.map { $0.string(forType: .fileURL) } == files.map { Optional($0.absoluteString) })
    #expect(selection.files(from: nil, in: rows) == files)
    selection.selectGroup(Array(rows.suffix(2)))
    #expect(selection.files(from: nil, in: rows) == Array(rows.suffix(2)).map(\.file))
}
