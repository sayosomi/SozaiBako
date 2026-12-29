import Foundation
import SozaiCore
import Testing

@Test("投稿時の実際の表記と根拠を版・投稿先別に保持し、再生成や規約変更で上書きしない")
func independentPostHistory() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let file = try tmp.file("本編.mov")
    let id = try await db.saveWork(video: file, info: WorkInfo(video: file))
    let short = try await db.saveVersion(work: id, video: tmp.file("短編.mov"), name: "短編", drt: nil)
    let source = try await db.register(tmp.file("SE.wav"), in: .materials)
    try await db.editUsage(id, action: .use(source))
    let rules = documented()
    try await db.saveLicense(rules, for: .asset(source), confirming: true)
    let initial = try await checkOf(db, id, .youtube)
    try await db.review(initial, item: #require(initial.items.first), checked: true)
    let checked = try await checkOf(db, id, .youtube)
    let url = "https://example.invalid/movie"
    let actual = "当日の表記\nテスト用"
    let first = try await db.savePost(checked, date: "2026-02-12", url: url, credits: actual)
    let x = try await checkOf(db, id, .x)
    try await db.savePost(x, date: "2026-02-13", url: url + "/2", credits: "X の表記")
    try await db.savePost(checkOf(db, short, .x), date: "2026-02-14", url: url + "/3", credits: "")
    var edited = rules
    edited.clauses[0].evidence = "新しい規約"
    edited.clauses[0].wording = "差し替え"
    try await db.saveLicense(edited, for: .asset(source), confirming: true)
    let updated = try await checkOf(db, id, .youtube)
    let draft = CreditDraft(text: updated.proposal.text, generated: updated.proposal.text)
    try await db.saveDraft(draft, version: id, platform: .youtube)
    await #expect(throws: PostError.stale) {
        try await db.savePost(checked, date: "2026-02-15", url: url, credits: "古い画面")
    }
    await #expect(throws: InfoError.date) {
        try await db.savePost(updated, date: "2026-02-30", url: url, credits: "")
    }
    await #expect(throws: InfoError.source) {
        try await db.savePost(updated, date: "2026-02-27", url: url + "?access_token=example", credits: "")
    }
    let reopened = try Catalog(locations: tmp.locations)
    let posts = try await reopened.posts(version: id, platform: .youtube)
    #expect(posts == [first])
    #expect(first.check.items.first?.checked != nil)
    #expect(first.check.items.first?.license?.clauses == rules.clauses)
    #expect(first.date == "2026-02-12" && first.url == url && first.credits == actual)
    #expect(try await reopened.posts(version: id, platform: .x).first?.credits == "X の表記")
    #expect(try await reopened.posts(version: short, platform: .x).first?.credits == "")
    #expect(try await reopened.posts(version: short, platform: .youtube).isEmpty)
}
