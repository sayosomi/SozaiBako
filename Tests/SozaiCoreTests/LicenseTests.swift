import Foundation
import SozaiCore
import Testing

func licenseFixture(_ role: LicenseRole = .material, name: String = "配布者") -> LicenseClause {
    var c = LicenseClause()
    c.role = role
    c.name = name
    c.url = "https://example.invalid/rules"
    c.evidence = "テスト用の控え\n再配布条件を参照"
    c.editing = .allowed
    c.commercial = .allowed
    c.credit = .required
    c.wording = "素材協力　" + name
    c.parent = .required
    c.workID = "nc123"
    return c
}

func documented(_ clauses: [LicenseClause] = [licenseFixture()]) -> LicenseRecord {
    var record = LicenseRecord()
    record.date = "2026-02-01"
    record.clauses = clauses
    return record
}

@Test("共通の条件を変更すると再確認に戻り、個別上書きには影響しない")
func licenseExceptions() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("素材/基本.png"), in: .materials)
    let b = try await db.register(tmp.file("素材/差分.png"), in: .materials)
    let key = LicenseKey.group("立ち絵")
    var common = documented([licenseFixture(.artist), licenseFixture(.character, name: "設定")])
    try await db.saveLicense(common, for: key, confirming: true, newMembers: [a, b])
    let initial = try await db.licenses()
    #expect(initial.effective(.asset(a))?.state == .checked)
    #expect(initial.effective(.asset(a)) == initial.effective(.asset(b)))
    var exception = common
    exception.clauses[1].commercial = .prohibited
    try await db.saveLicense(exception, for: .asset(b), confirming: true)
    common.clauses[0].evidence = "更新後の規約"
    try await db.saveLicense(common, for: key, confirming: false)
    let other = try Catalog(locations: tmp.locations)
    let after = try await other.licenses()
    #expect(after.effective(.asset(a))?.state == .outdated)
    #expect(after.effective(.asset(a))?.revision != initial.effective(.asset(a))?.revision)
    #expect(after.effective(.asset(b))?.clauses == exception.clauses)
    #expect(after.effective(.asset(b))?.state == .checked)
    try await other.useGroupLicense(b)
    #expect(try await other.licenses().effective(.asset(b)) == after.effective(.asset(a)))
    try await other.assignSet([a], name: nil)
    #expect(try await other.licenses().effective(.asset(a)) == nil)
    await #expect(throws: LicenseError.missing) {
        try await other.saveLicense(common, for: .group("未完了"), confirming: false, newMembers: [a, -9])
    }
    let book = try await other.licenses()
    #expect(book.groups == ["立ち絵"] && book.memberships[a] == nil)
}

@Test("推定を許可とせず、話者とソフトの条件・URL・確認日の欠落を検出する")
func distinctLicenses() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let key = LicenseKey.supplement("録音")
    var input = documented([licenseFixture(.software), licenseFixture(.speaker)])
    try await db.saveLicense(input, for: key, confirming: false)
    #expect(try await db.licenses().record(key)?.state == .unknown)
    input.clauses[1].credit = .limited
    await #expect(throws: LicenseError.incomplete) { try await db.saveLicense(input, for: key, confirming: true) }
    input.clauses[1].terms = "対象に応じた表記を確認"
    input.clauses[0].url = "https://example.invalid/rule?token=example"
    await #expect(throws: InfoError.source) { try await db.saveLicense(input, for: key, confirming: true) }
    input.clauses[0].url = ""
    input.date = ""
    await #expect(throws: LicenseError.incomplete) { try await db.saveLicense(input, for: key, confirming: true) }
    input.date = "2026-02-02"
    try await db.saveLicense(input, for: key, confirming: true)
    let final = try #require(try await db.licenses().record(key))
    #expect(final.state == .checked)
    #expect(final.clauses.map(\.credit) == [.required, .limited])
}
