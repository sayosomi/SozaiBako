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
