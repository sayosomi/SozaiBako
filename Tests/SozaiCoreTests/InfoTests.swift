import Foundation
import SozaiCore
import Testing

@Test("配布元だけの一括更新で固有メモと実ファイルを保ち、再起動後も複合条件で探せる")
func bulkInfo() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let original = try tmp.file("素材/001.wav")
    let a = try await db.register(original, in: .materials)
    let b = try await db.register(tmp.file("素材/002.wav"), in: .materials)
    let c = try await db.register(tmp.file("素材/003.wav"), in: .materials)
    try await db.edit([a], changes: [.title: "  朝の音 ", .tags: "BGM, 静か、BGM", .note: "春\n小鳥",
                                    .author: "作者A", .acquired: "2024-02-29"])
    try await db.edit([b], changes: [.note: "昼"])
    let before = try await db.assets(in: .materials)
    var draft = InfoDraft(Array(before.prefix(2)))
    #expect(draft.mixed.contains(.note))
    draft.fields[.note] = "未チェック"
    #expect(draft.changes.isEmpty)
    let url = "https://example.invalid/works?id=1#credit"
    draft.fields[.source] = url
    draft.enabled = [.source]
    try await db.edit(draft.ids, changes: draft.changes)
    let again = try Catalog(locations: tmp.locations)
    let saved = try await again.assets(in: .materials)
    #expect(saved.map(\.note) == ["春\n小鳥", "昼", ""])
    #expect(saved.map(\.source) == [url, url, ""])
    #expect(saved.map(\.displayName) == ["朝の音", "002", "003"])
    #expect(saved.first?.tags == "BGM, 静か")
    #expect(saved.first?.file.lastPathComponent == "001.wav")
    #expect(try Data(contentsOf: original) == Data("original".utf8))
    var q = LibraryQuery()
    q.text = "朝 001 bgm 小鳥 作者a 2024-02 example"
    #expect(q.results(in: saved).map(\.id) == [a])
    q.text = ""
    q.missingSource = true
    #expect(q.results(in: saved).map(\.id) == [c])
    var single = InfoDraft([saved[0]])
    single.fields[.title] = ""
    #expect(single.changes == [.title: ""])
    try await again.edit(single.ids, changes: single.changes)
    let cleared = try await again.assets(in: .materials)
    #expect(cleared.first?.displayName == "001")
    #expect(cleared.first?.author == "作者A")
}

@Test("取消・不正入力・一括変更の途中の失敗で元の記録を変えない")
func rejectedInfo() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let id = try await db.register(tmp.file("素材/a.png"), in: .materials)
    try await db.edit([id], changes: [.note: "元"])
    let saved = try await db.assets(in: .materials)
    var draft = InfoDraft(saved)
    draft.fields[.note] = "仮"
    #expect(draft.changes[.note] == "仮")
    #expect(InfoDraft(saved).changes.isEmpty)
    await #expect(throws: CatalogError.unknownRecord) {
        try await db.edit([id, 900], changes: [.note: "保存不可"])
    }
    await #expect(throws: InfoError.date) {
        try await db.edit([id], changes: [.acquired: "2025-02-29"])
    }
    for url in ["文字列", "https://guest@example.invalid/", "https://example.invalid/?Signature=test",
                "https://example.invalid/sound#access_token=demo", "https://example.invalid/?api_key=demo",
                "https://example.invalid/?password=demo", "https://example.invalid/#/asset?api-key=test"] {
        await #expect(throws: InfoError.source) { try await db.edit([id], changes: [.source: url]) }
    }
    let actual = try await db.assets(in: .materials)
    #expect(actual == saved)
}

@Test("補助ボタンをなくしても既存メモの文言・全入力項目・確認済み利用条件をそのまま保持する")
func preserveMemoAndDetails() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let file = try tmp.file("synthetic.png")
    let id = try await db.register(file, in: .materials)
    let note = "冒頭に使う\nサムネ候補\n次回も使う"
    let originalFields: [AssetField: String] = [
        .title: "元の表示名", .tags: "春, テスト", .source: "https://example.invalid/source",
        .author: "作者", .acquired: "2026-04-01", .note: note
    ]
    try await db.edit([id], changes: originalFields)
    try await db.saveLicense(documented(), for: .asset(id), confirming: true)
    let before = try await db.assets(in: .materials)
    let license = try #require(try await db.licenses().effective(.asset(id)))
    #expect(license.state == .checked)
    var draft = InfoDraft(before)
    var displayed = originalFields
    displayed[.tags] = "春 テスト"
    #expect(draft.fields == displayed)
    #expect(draft.changes.isEmpty)
    draft.fields[.title] = "新しい表示名"
    draft.fields[.tags] = "春 変更"
    draft.fields[.source] = "https://example.invalid/updated"
    draft.fields[.author] = "新しい作者"
    draft.fields[.acquired] = "2026-04-02"
    #expect(draft.changes[.note] == nil)
    _ = try await db.applyInfo(InfoAssist.changes(before, fields: draft.changes, filling: false))
    let reopened = try Catalog(locations: tmp.locations)
    let after = try await reopened.assets(in: .materials)
    #expect(InfoDraft(after).fields == draft.fields)
    #expect(after.first?.note == note)
    #expect(try await reopened.licenses().effective(.asset(id)) == license)
    #expect(after.first?.file == before.first?.file)
    #expect(try Data(contentsOf: file) == Data("original".utf8))
    var cancelled = InfoDraft(after)
    cancelled.fields[.note] = "保存しない"
    #expect(cancelled.changes[.note] == "保存しない")
    #expect(try await reopened.assets(in: .materials) == after)
    let invalid = InfoAssist.changes(after, fields: [.source: "https://example.invalid/?token=synthetic"], filling: false)
    await #expect(throws: InfoError.source) { _ = try await reopened.applyInfo(invalid) }
    #expect(try await reopened.assets(in: .materials) == after)
    #expect(try await reopened.licenses().effective(.asset(id)) == license)
}
