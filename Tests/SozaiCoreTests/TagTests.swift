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


@Test("新規入力はスペースと旧区切り、保存済みの複数語と引用符は往復して保持する")
func tagTextCompatibility() {
    #expect(TagText.input("BGM 静か　春, 夏、秋，冬\n春") == ["BGM","静か","春","夏","秋","冬"])
    let old = ["two words", "全角　空白", "引用\"符", "逆\\線", "BGM"]
    let stored = old.joined(separator: "、")
    #expect(TagText.stored(stored) == old)
    #expect(TagText.input(TagText.display(old)) == old)
    #expect(TagText.input(#""two words" 春 "two words""#) == ["two words","春"])
    #expect(TagText.input(#""既存,タグ""#) == nil)
    #expect(TagText.input(#""閉じていない"#) == nil)
    #expect(TagText.input(#""閉じた"続き"#) == nil)
    #expect(TagText.input(" \t　") == [])
}


@Test("旧複数語タグの情報編集・新規スペース入力・候補・検索・一括Undo")
func spaceTagsInfoRoundTrip() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    try await db.edit([a,b], changes: [.tags: "two words, 静か"])
    let old = try await db.assets(in: .materials)
    var single = InfoDraft([old[0]])
    #expect(single.fields[.tags] == #""two words" 静か"#)
    #expect(single.changes.isEmpty && !single.invalidTags)
    single.fields[.note] = "別項目"
    #expect(single.changes == [.note:"別項目"])
    var bulk = InfoDraft(old)
    bulk.enabled = [.tags]
    bulk.fields[.tags] = #""two words" 静か　春 春 後"#
    #expect(bulk.changes[.tags] == "two words, 静か, 春, 後")
    let receipt = try #require(try await db.applyInfo(InfoAssist.changes(old, fields: bulk.changes, filling:false)))
    let saved = try await db.assets(in:.materials)
    #expect(saved.allSatisfy { $0.tagList == ["two words","静か","春","後"] })
    #expect(InfoDraft(saved).fields[.tags] == #""two words" 静か 春 後"#)
    #expect(try await db.recentTags(for:saved).contains("春"))
    var exact = LibraryQuery()
    exact.expression = #"tag:="two words""#
    #expect(exact.results(in:saved).map(\.id) == [a,b])
    exact.expression = "tag:=two"
    #expect(exact.results(in:saved).isEmpty)
    let choices = TagChoices([], among:saved)
    #expect(choices.suggestions(#""two words""#, recent:[]).more == ["two words"])
    #expect(choices.suggestions("two words", recent:[]).more.isEmpty)
    try await db.undoEdit(receipt)
    #expect(try await db.assets(in:.materials) == old)
    bulk.fields[.tags] = #""broken"#
    #expect(bulk.invalidTags)
    #expect(bulk.changes[.tags] == nil)
    var registration = Registration()
    registration.addTag("two words")
    let accepted = registration.add("春　夏 春")
    #expect(accepted)
    #expect(registration.tags == ["two words","春","夏"])
    let invalid = registration.add(#""broken"#)
    #expect(!invalid)
    #expect(registration.tags == ["two words","春","夏"])
}

@Test("新規入力・候補追加・既存タグ照合は完全一致検索と同じ同値判定、旧表記とUndoは保持")
func tagEquivalentAuthoring() async throws {
    let input = "BGM bgm ＢＧＭ"
    #expect(TagText.input(input) == ["BGM"])
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.png"), in:.materials)
    let b = try await db.register(tmp.file("b.png"), in:.materials)
    try await db.edit([a], changes:[.tags:"BGM, bgm, ＢＧＭ, two words"])
    let old = try await db.assets(in:.materials)
    #expect(old[0].tagList == ["BGM","bgm","ＢＧＭ","two words"])
    var single = InfoDraft([old[0]])
    #expect(single.fields[.tags] == #"BGM bgm ＢＧＭ "two words""# && single.changes.isEmpty)
    single.fields[.note] = "別項目"
    let note = try #require(try await db.applyInfo(InfoAssist.changes([old[0]],fields:single.changes,filling:false)))
    #expect(try await db.assets(in:.materials).first?.tags == old[0].tags)
    try await db.undoEdit(note)
    var form = Registration(); form.add(input); form.addTag("bgm")
    #expect(form.tags == ["BGM"])
    var dedicated = TagEdit()
    dedicated.addTags(["BGM","bgm"])
    dedicated.addTags(["ＢＧＭ"])
    #expect(dedicated.adding == ["BGM"] && dedicated.isAdding("bgm"))
    dedicated.toggle("ＢＧＭ")
    #expect(dedicated.adding.isEmpty)
    dedicated.addTags(["BGM","NEW"])
    dedicated.addTags(["new","ＮＥＷ"])
    #expect(dedicated.adding == ["BGM","NEW"])
    let receipt = try #require(try await db.applyTags(dedicated,to:old))
    let updated = try await db.assets(in:.materials)
    #expect(updated[0].tagList == ["BGM","bgm","ＢＧＭ","two words","NEW"])
    #expect(updated[1].tagList == ["BGM","NEW"])
    #expect(try await db.recentTags(for:updated).filter { TagText.equivalent($0,"NEW") } == ["NEW"])
    var q = LibraryQuery(); q.expression = "tag:=ｂｇｍ"
    #expect(q.results(in:updated).map { $0.id } == [a,b])
    try await db.undoEdit(receipt)
    #expect(try await db.assets(in:.materials) == old)
    var bulk = InfoDraft(old); bulk.enabled = [.tags]; bulk.fields[.tags] = input
    #expect(bulk.changes[.tags] == "BGM")
    let overwrite = try #require(try await db.applyInfo(InfoAssist.changes(old,fields:bulk.changes,filling:false)))
    #expect(try await db.assets(in:.materials).map { $0.tagList } == [["BGM"],["BGM"]])
    try await db.undoEdit(overwrite)
    #expect(try await db.assets(in:.materials) == old)
    #expect(dedicated.changes([old[0]]).first?.fields[.tags] == "BGM, bgm, ＢＧＭ, two words, NEW")
}
