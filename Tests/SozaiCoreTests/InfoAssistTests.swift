import Foundation
import SozaiCore
import Testing

@Test("素材情報は配布元を対で補完・日付は空欄だけ・メモ追記。履歴は重複せず一括取消可能")
func assistInformation() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    _ = try await db.register(tmp.file("c.wav"), in: .materials)
    _ = try await db.register(tmp.file("d.png"), in: .materials)
    try await db.edit([a], changes: [.author: "元", .acquired: "2023-12-31", .note: "一行目"])
    try await db.edit([b], changes: [.source: "https://example.org", .note: "改行済み\n"])
    let before = try await db.assets(in: .materials)
    let url = "https://example.org/page"
    let day = InfoAssist.day(-1)
    #expect(day != InfoAssist.day(0))
    let changes = InfoAssist.changes(before, fields: [.source: url, .author: "青空", .note: "次回も使う",
                                                      .acquired: day, .title: "対象外"], filling: true)
    let receipt = try #require(try await db.applyInfo(changes))
    let next = try await db.assets(in: .materials)
    #expect(next.map(\.note) == ["一行目\n次回も使う", "改行済み\n次回も使う", "次回も使う", "次回も使う"])
    #expect(next.map(\.acquired) == ["2023-12-31", day, day, day])
    #expect(next.map(\.author) == ["元", "", "青空", "青空"])
    #expect(next.map(\.source) == ["", "https://example.org", url, url])
    #expect(next.allSatisfy { $0.title.isEmpty && $0.reviewState == .unknown })
    let pairs = try await Catalog(locations: tmp.locations).recentSources(in: next)
    #expect(pairs.map(\.url) == [url, "https://example.org"])
    #expect(pairs.first?.author == "青空")
    try await db.undoEdit(receipt)
    #expect(try await db.assets(in: .materials) == before)
    let explicit = InfoAssist.changes(before, fields: [.note: ""], filling: false)
    #expect(explicit.count == 2)
    _ = try await db.applyInfo(explicit)
    #expect(try await db.assets(in: .materials).allSatisfy { $0.note.isEmpty })
}

@Test("編集中に作者だけ登録されても別の配布元を結びつけない。不正なURLは全件保存しない")
func protectSourcePair() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    _ = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    let old = try await db.assets(in: .materials)
    try await db.edit([b], changes: [.author: "先着"])
    let stale = InfoAssist.changes(old, fields: [.source: "https://example.org"], filling: true)
    await #expect(throws: CatalogError.unknownRecord) { _ = try await db.applyInfo(stale) }
    let invalid = InfoAssist.changes(old, fields: [.source: "https://example.org/?token=x"], filling: true)
    await #expect(throws: InfoError.source) { _ = try await db.applyInfo(invalid) }
    let after = try await db.assets(in: .materials)
    #expect(after.map(\.source) == ["", ""])
    #expect(after.last?.author == "先着")
}
