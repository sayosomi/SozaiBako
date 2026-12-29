import Foundation
import SozaiCore
import Testing

@Test("同じ種類の履歴・頻度を優先し、検索では別の種類の既存タグも再利用")
func tagCandidates() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    let c = try await db.register(tmp.file("c.wav"), in: .materials)
    _ = try await db.register(tmp.file("d.png"), in: .materials)
    try await db.edit([a], changes: [.tags: "春、桜"])
    try await db.edit([b], changes: [.tags: "桜, 卒業"])
    try await db.edit([c], changes: [.tags: "SE, 春"])
    let all = try await db.assets(in: .materials)
    let options = TagChoices([all[3]], among: all)
    #expect(options.frequent.first == "桜")
    let recent = try await Catalog(locations: tmp.locations).recentTags(for: [all[3]])
    #expect(try await db.recentTags(for: [all[2]]) == ["春", "SE"])
    #expect(options.suggestions("", recent: recent).recent == ["卒業", "桜", "春"])
    #expect(options.suggestions("se", recent: recent).more == ["SE"])
    #expect(options.suggestions(" 夜 ", recent: recent).more == ["夜"])
    #expect(options.suggestions("春、夏", recent: recent).more.isEmpty)
}

@Test("タグの共通・一部を見分け、選んだ変更だけをまとめて保存。競合時は全件戻す")
func tagChanges() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    try await db.edit([a], changes: [.tags: "春、桜、青"])
    try await db.edit([b], changes: [.tags: "桜, 卒業"])
    let all = try await db.assets(in: .materials)
    let options = TagChoices(all, among: all)
    #expect(options.counts == ["青": 1, "桜": 2, "春": 1, "卒業": 1])
    var edit = TagEdit()
    edit.toggle("青", remove: true)
    edit.toggle("青", remove: true)
    #expect(edit.changes(all).isEmpty)
    edit.toggle("春")
    #expect(edit.changes(all).map(\.asset.id) == [b])
    edit.toggle("桜", remove: true)
    edit.toggle("花")
    #expect(try await db.assets(in: .materials) == all)
    try await db.edit([b], changes: [.tags: "卒業"])
    await #expect(throws: CatalogError.unknownRecord) { try await db.applyTags(edit, to: all) }
    let fresh = try await db.assets(in: .materials)
    #expect(fresh[0] == all[0])
    try await db.applyTags(edit, to: fresh)
    #expect(try await db.assets(in: .materials).map(\.tags) == ["春, 青, 花", "卒業, 春, 花"])
}

@Test("直前の追加分だけを再利用し、既存のタグを残して戻す。競合は巻き戻す")
func repeatAndUndoTags() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    try await db.edit([a], changes: [.tags: "元, 青"])
    try await db.edit([b], changes: [.tags: "元"])
    let old = try await db.assets(in: .materials)
    var edit = TagEdit()
    edit.toggle("元", remove: true)
    #expect(edit.additionsOnly.adding.isEmpty)
    #expect(edit.additionsOnly.removing.isEmpty)
    edit.toggle("青")
    edit.toggle("空")
    let receipt = try #require(try await db.applyTags(edit.additionsOnly, to: old))
    let saved = try await db.assets(in: .materials)
    #expect(saved.map(\.tags) == ["元, 青, 空", "元, 青, 空"])
    #expect(edit.additionsOnly.changes(saved).isEmpty)
    try await db.undoEdit(receipt)
    #expect(try await db.assets(in: .materials) == old)
    let again = try #require(try await db.applyTags(edit.additionsOnly, to: old))
    try await db.edit([b], changes: [.tags: "別"])
    await #expect(throws: CatalogError.unknownRecord) { try await db.undoEdit(again) }
    #expect(try await db.assets(in: .materials).map(\.tags) == ["元, 青, 空", "別"])
}

@Test("旧キーの衝突や解除を保ち、入力と変換中は反復・取消を拾わない")
func repeatAndUndoBindings() throws {
    var old = Shortcuts()
    old.bindings[.repeatTags] = nil
    old.bindings[.undoEdit] = nil
    old.bindings[.search] = KeyAction.repeatTags.initial
    let data = try JSONEncoder().encode(old)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["revision"] = 5
    let layout = KeyboardLayout([17: "t", 6: "z"])
    var keys = try JSONDecoder().decode(Shortcuts.self, from: JSONSerialization.data(withJSONObject: json))
    keys.upgrade(layout: layout)
    #expect(keys.bindings[.repeatTags] == nil)
    #expect(keys.bindings[.undoEdit] == KeyAction.undoEdit.initial)
    #expect(KeyAction.undoEdit.materialDetail(in: .materials, count: 0) == .undoEdit)
    #expect(KeyAction.repeatTags.materialDetail(in: .footage, count: 1) == nil)
    #expect(KeyAction.repeatTags.materialDetail(in: .materials, count: 2) == .repeatTags)
    for (code, key) in [(UInt16(17), KeyAction.repeatTags), (6, .undoEdit)] {
        let config = Shortcuts()
        func action(_ typing: Bool, _ composing: Bool) -> KeyAction? {
            config.localAction(code: code, modifiers: key.initial.modifiers, layout: layout,
                               editing: typing, composing: composing)
        }
        #expect(action(false, false) == key)
        #expect(action(true, false) == nil)
        #expect(action(false, true) == nil)
    }
}
