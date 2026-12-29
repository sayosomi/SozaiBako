import Foundation
@testable import SozaiCore
import Testing

func checkOf(_ db: Catalog, _ id: Int64, _ platform: Platform) async throws -> PublicationCheck {
    try #require(try await db.versionList().first { $0.id == id }?.checks[platform])
}

@Test("投稿先・版ごとに確認を分離し、規約変更後は古い確認を無効にする")
func platformChecks() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let video = try tmp.file("本編.mov")
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    let short = try await db.saveVersion(work: work, video: tmp.file("短編.mov"), name: "短編", drt: nil)
    let a = try await db.register(tmp.file("曲.wav"), in: .materials)
    let b = try await db.register(tmp.file("効果音.wav"), in: .materials)
    try await db.editUsage(work, action: .use(a))
    try await db.editUsage(short, action: .use(b))
    let unconfirmed = try await checkOf(db, work, .youtube)
    let first = try #require(unconfirmed.items.first)
    await #expect(throws: LicenseError.incomplete) { try await db.review(unconfirmed, item: first, checked: true) }
    try await db.saveLicense(documented(), for: .asset(a), confirming: true)
    let start = try await checkOf(db, work, .youtube)
    try await db.review(start, item: #require(start.items.first), checked: true)
    let next = try Catalog(locations: tmp.locations)
    #expect(try await !checkOf(next, work, .youtube).needsReview)
    #expect(try await checkOf(next, work, .niconico).needsReview)
    #expect(try await checkOf(next, work, .x).needsReview)
    #expect(try await checkOf(next, short, .youtube).outstanding.first?.source.asset == b)
    var q = LibraryQuery()
    q.uncheckedPlatform = .youtube
    let result = try await q.results(in: next.scan(.works).items)
    #expect(result.map(\.id) == [work])
    let hit = try #require(result.first)
    let focus = try #require(q.firstReview(in: hit, preferred: work))
    #expect(focus.platform == .youtube && focus.version == short)
    var all = LibraryQuery()
    all.workFilter = .review
    let across = try #require(all.firstReview(in: hit, preferred: work))
    #expect(across.platform == .niconico && across.version == work)
    try await db.saveLicense(documented(), for: .asset(b), confirming: true)
    let second = try await checkOf(db, short, .youtube)
    try await db.review(second, item: #require(second.items.first), checked: true)
    #expect(try await q.results(in: next.scan(.works).items).isEmpty)
    var changed = documented()
    changed.clauses[0].terms = "条件を変更"
    try await db.saveLicense(changed, for: .asset(a), confirming: true)
    #expect(try await checkOf(next, work, .youtube).needsReview)
    #expect(try await !checkOf(next, short, .youtube).needsReview)
    #expect(try await q.results(in: next.scan(.works).items).count == 1)
    await #expect(throws: LicenseError.incomplete) { try await next.review(start, item: start.items[0], checked: true) }
}

@Test("同じ位置の別版の補足、名前の訂正前後で条件を使い回さない")
func supplementsByVersion() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let video = try tmp.file("作品.mov")
    let id = try await db.saveWork(video: video, info: WorkInfo(video: video))
    try await db.editUsage(id, action: .named("モデルA"))
    let before = try await checkOf(db, id, .x)
    let source = try #require(before.items.first?.source)
    let key = source.licenseKey(version: id)
    try await db.saveLicense(documented(), for: key, confirming: true)
    #expect(try await db.licenses().record(source.licenseKey(version: id + 1)) == nil)
    try await db.editUsage(id, replacing: source.id, action: .named("モデルB"))
    let edited = try await checkOf(db, id, .x)
    #expect(edited.items.first?.state == .unknown)
    #expect(edited.items.first?.source.licenseKey(version: id) != key)
}
