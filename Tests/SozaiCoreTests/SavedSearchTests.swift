import Foundation
import SozaiCore
import Testing

@Test("保存した検索は再起動・素材追加・配布元入力後の一覧から毎回判定する")
func dynamicSearch() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let old = try tmp.file("素材/BGM.png")
    var folders = LibraryFolders()
    try folders.choose(old.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    var q = LibraryQuery()
    q.type = .audio
    q.missingSource = true
    q.text = "BGM"
    var book = SearchBook()
    let id = try book.save(q, name: "配布元待ち", in: .materials)
    let restored = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    let saved = try #require(restored.entry(id))
    let before = try await db.scan(.materials)
    #expect(saved.query.results(in: before.items).isEmpty)
    _ = try tmp.file("素材/連番.wav")
    _ = try tmp.file("素材/BGM01.wav")
    let found = try await db.scan(.materials)
    #expect(saved.query.results(in: found.items).map(\.file.lastPathComponent) == ["BGM01.wav"])
    let clip = try #require(found.items.first { $0.file.lastPathComponent == "連番.wav" })
    try await db.edit([clip.id], changes: [.tags: "BGM"])
    let tagged = try await db.scan(.materials)
    #expect(saved.query.results(in: tagged.items).count == 2)
    try await db.edit([clip.id], changes: [.source: "https://example.invalid/page"])
    let final = try await db.scan(.materials)
    #expect(saved.query.results(in: final.items).count == 1)
    // 走査時の付属確認状態は台帳だけの取得結果には含まれない。
    // 同じ種類の取得結果を削除の前後で比較し、両方が変化しないことを確かめる。
    let ledger = try await db.assets(in: .materials)
    book.delete(id)
    #expect(try await db.assets(in: .materials) == ledger)
    #expect(try await db.scan(.materials).items == final.items)
}

@Test("検索の同名・空欄を拒否し、編集・別名保存・非表示・削除を区別する")
func savedSearchActions() throws {
    var book = SearchBook()
    let id = try book.save(LibraryQuery(), name: " BGM ", in: .materials)
    #expect(throws: SearchError.duplicate) { try book.save(LibraryQuery(), name: "ｂｇｍ", in: .materials) }
    #expect(throws: SearchError.empty) { try book.save(LibraryQuery(), name: " ", in: .materials) }
    var changed = LibraryQuery()
    changed.favoritesOnly = true
    let original = try book.save(changed, name: "BGM", in: .materials, replacing: id)
    let copy = try book.save(changed, name: "星付き", in: .materials)
    let other = try book.save(LibraryQuery(), name: "星付き", in: .footage)
    #expect(id == original && copy != original)
    #expect(book.entry(original)?.query == changed)
    var layout = SidebarLayout()
    layout.hidden.insert(.saved(copy))
    #expect(layout.arranged(book.entries.map { .saved($0.id) }) == [.saved(id), .saved(other)])
    book.delete(id)
    #expect(book.entry(copy)?.name == "星付き" && book.entry(id) == nil)
    #expect(throws: SearchError.missing) { try book.save(changed, name: "追加", in: .materials, replacing: id) }
}

@Test("以前のキー設定と手動解除を尊重し、検索欄からも条件を開ける")
func searchKeys() throws {
    let layout = KeyboardLayout([1: "s", 3: "f"])
    let mods: KeyModifiers = [.shift, .command]
    var current = Shortcuts()
    #expect(current.localAction(code: 1, modifiers: mods, layout: layout, editing: true, composing: false) == .conditions)
    #expect(current.localAction(code: 1, modifiers: mods, layout: layout, editing: true, composing: true) == nil)
    current.bindings[.conditions] = nil
    func loaded(_ config: Shortcuts, old: Bool) throws -> Shortcuts {
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(config)) as? [String: Any])
        if old { json.removeValue(forKey: "revision") }
        var value = try JSONDecoder().decode(Shortcuts.self, from: JSONSerialization.data(withJSONObject: json))
        value.upgrade(layout: layout)
        return value
    }
    #expect(try loaded(current, old: true).bindings[.conditions] == KeyAction.conditions.initial)
    #expect(try loaded(current, old: false).bindings[.conditions] == nil)
    current.bindings[.search] = KeyAction.conditions.initial
    #expect(try loaded(current, old: true).bindings[.conditions] == nil)
}
