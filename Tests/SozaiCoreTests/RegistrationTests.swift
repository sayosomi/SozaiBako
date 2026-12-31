import Foundation
import SozaiCore
import Testing

private func latestBatch(_ tmp: TestStorage, count: Int = 3) async throws -> (Catalog, [Asset]) {
    let db = try Catalog(locations: tmp.locations)
    let root = try tmp.file("素材/既存.png").deletingLastPathComponent()
    var folders = LibraryFolders()
    try folders.choose(root, for: .materials)
    try await db.save(folders)
    _ = try await db.scan(.materials)
    for index in 0..<count { _ = try tmp.file("素材/セット/絵\(index).png") }
    return (db, try await db.scan(.materials).items.filter(InboxFilter.latest.matches))
}

@Test("50件から2件を範囲で外して登録。反転、未確認の共通条件、個別の保持、除外と取消")
func intakeFifty() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp, count: 50)
    var selection = RegistrationSelection(items)
    #expect(selection.selected.count == 50)
    selection.toggle(7)
    selection.toggle(8, range: true)
    #expect(selection.selected.count == 48)
    selection.invert()
    #expect(selection.selected == Set([items[7].id, items[8].id]))
    selection.selectAll(false)
    #expect(selection.selected.isEmpty)
    selection.selectAll(true)
    selection.toggle(1)
    selection.toggle(0, range: true)
    let first = items[2].id
    try await db.edit([first], changes: [.tags: "背景", .note: "元", .author: "先着"])
    var direct = LicenseRecord()
    direct.clauses[0].terms = "個別"
    try await db.saveLicense(direct, for: .asset(first), confirming: false)
    let before = try await db.scan(.materials).items
    var form = Registration()
    form.name = "絵"
    form.grouped = true
    form.sameURL = true
    form.fields[.source] = "https://example.org/pics"
    form.fields[.author] = "作者"
    form.fields[.note] = "追記"
    form.add("春　桜、背景，春")
    form.terms = "規約を後で確認"
    let targets = before.filter { selection.selected.contains($0.id) }
    let receipt = try await db.registerBatch(form, items: targets)
    #expect(receipt.count == 48)
    let after = try await db.scan(.materials).items
    var untouched = LibraryQuery()
    untouched.expression = "is:latest -has:tag"
    #expect(untouched.results(in: after).map(\.id) == items.prefix(2).map(\.id))
    #expect(after.allSatisfy { $0.arrival?.notify != true })
    #expect(after.filter(InboxFilter.latest.matches).count == 50)
    let example = try #require(after.first { $0.id == first })
    #expect(example.author == "先着" && example.source.isEmpty)
    #expect(example.tags == "背景, 春, 桜" && example.note == "元\n追記")
    let book = try await db.licenses()
    #expect(book.memberships.count == 48)
    #expect(book.effective(.asset(first))?.clauses.first?.terms == "個別")
    let record = try #require(book.record(.group("絵")))
    #expect(record.state == .unknown && record.clauses[0].terms == form.terms)
    #expect(record.clauses[0].url == form.fields[.source])
    let reopened = try Catalog(locations: tmp.locations)
    #expect(try await reopened.scan(.materials).items == after)
    try await db.undoEdit(receipt)
    let restored = try await db.scan(.materials).items
    #expect(restored.filter(InboxFilter.latest.matches).count == 50)
    #expect(restored.map(\.tags) == before.map(\.tags))
    #expect(restored.map(\.source) == before.map(\.source))
    #expect(restored.map(\.note) == before.map(\.note))
    #expect(try await db.licenses().groups.isEmpty)
    #expect(try await db.licenses().memberships.isEmpty)
    #expect(try await db.licenses().record(.asset(first))?.clauses.first?.terms == "個別")
}

@Test("規約の検証失敗、重複登録、別条件の同名セット、後の変更に対する取消は全件保全")
func registrationRollback() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp)
    var form = Registration()
    form.grouped = true
    form.name = "共通"
    form.add("青")
    form.termsURL = "URLではない"
    await #expect(throws: InfoError.source) { _ = try await db.registerBatch(form, items: items) }
    #expect(try await db.scan(.materials).items.filter(InboxFilter.latest.matches) == items)
    form.termsURL = "https://example.org/terms"
    let first = try await db.registerBatch(form, items: [items[0]])
    await #expect(throws: RegistrationError.outdated) { _ = try await db.registerBatch(form, items: [items[0]]) }
    form.terms = "変更"
    await #expect(throws: LicenseError.duplicateSet) { _ = try await db.registerBatch(form, items: [items[1]]) }
    form.terms = ""
    let second = try await db.registerBatch(form, items: [items[1]])
    await #expect(throws: RegistrationError.outdated) { try await db.undoEdit(first) }
    try await db.undoEdit(second)
    #expect(try await db.licenses().memberships == [items[0].id: "共通"])
    var record = try #require(try await db.licenses().record(.group("共通")))
    record.clauses[0].terms = "編集済み"
    try await db.saveLicense(record, for: .group("共通"), confirming: false)
    await #expect(throws: RegistrationError.outdated) { try await db.undoEdit(first) }
    #expect(try await db.scan(.materials).items.filter { $0.tags == "青" }.map(\.id) == [items[0].id])
    #expect(try await db.licenses().memberships.count == 1)
}

@Test("セットなし登録、空の登録拒否、所属と後から入力した値を保護")
func ungroupedRegistration() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp)
    var form = Registration()
    await #expect(throws: RegistrationError.empty) { _ = try await db.registerBatch(form, items: items) }
    try await db.saveLicense(LicenseRecord(), for: .group("前"), confirming: false, newMembers: [items[0].id])
    form.grouped = true
    form.name = "後"
    form.add("空")
    await #expect(throws: RegistrationError.assigned) { _ = try await db.registerBatch(form, items: items) }
    form.grouped = false
    let receipt = try await db.registerBatch(form, items: items)
    #expect(try await db.licenses().groups == ["前"])
    #expect(try await db.licenses().memberships[items[0].id] == "前")
    try await db.edit([items[2].id], changes: [.tags: "編集済み"])
    await #expect(throws: CatalogError.unknownRecord) { try await db.undoEdit(receipt) }
    #expect(try await db.scan(.materials).items.filter(InboxFilter.latest.matches).map(\.tags) == ["空", "空", "編集済み"])
    #expect(try await db.assets(in: .materials).last?.tags == "編集済み")
}

@Test("下書きを閉じた後で最後のタグを消した素材は日付だけでは保存しない")
func staleRegistration() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp)
    try await db.edit(items.map(\.id), changes: [.tags: "一時"])
    let paused = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    try await db.edit([items[2].id], changes: [.tags: ""])
    let current = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    await #expect(throws: RegistrationError.outdated) { _ = try await db.registerBatch(Registration(), items: paused) }
    await #expect(throws: RegistrationError.empty) { _ = try await db.registerBatch(Registration(), items: current) }
    #expect(try await db.scan(.materials).items.filter(InboxFilter.latest.matches) == current)
}

@Test("まとめて入力の投稿用項目は選択分だけに保存し取り消しで元に戻す")
func registerPostingMetadata() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp)
    var form = Registration()
    form.posting = PostingPatch(id: "sm123 nc456", required: true, wording: "登録時の表記")
    await #expect(throws: PostingError.id) { _ = try await db.registerBatch(form, items: [items[0], items[1]]) }
    #expect(try await db.scan(.materials).items.filter(InboxFilter.latest.matches) == items)
    form.posting.id = "sm123"
    let receipt = try await db.registerBatch(form, items: [items[0], items[1]])
    let after = try await db.scan(.materials).items.filter { items.map(\.id).contains($0.id) }
    #expect(after.filter(InboxFilter.latest.matches).map(\.id) == items.map(\.id))
    #expect(after.prefix(2).allSatisfy { $0.posting.ids == ["sm123"] && $0.posting.required && $0.posting.wordings == ["登録時の表記"] })
    #expect(after.last?.posting == items[2].posting)
    #expect(try await db.licenses().memberships.isEmpty)
    try await db.undoEdit(receipt)
    let restored = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    #expect(restored.map(\.id) == items.map(\.id))
    #expect(restored.map(\.posting) == items.map(\.posting))
    #expect(restored.map { InfoDraft([$0]).fields } == items.map { InfoDraft([$0]).fields })
    // 通知済みフラグは従来どおり取り消しでも再通知しない。
    #expect(restored.allSatisfy { $0.arrival?.notify == false })
}

@Test("個別入力は即座に未入力検索へ反映。新着は入力方法によらず最後に検出した一組だけ")
func recentMaterialEdits() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp, count: 2)
    var missing = LibraryQuery()
    missing.expression = "is:latest -has:tag"
    var latest = LibraryQuery()
    latest.inbox = .latest
    try await db.edit([items[0].id], changes: [.tags: "個別", .source: "https://example.invalid/test"])
    let after = try await db.scan(.materials).items
    #expect(missing.results(in: after).map(\.id) == [items[1].id])
    #expect(latest.results(in: after).map(\.id) == items.map(\.id))
    var form = Registration()
    form.add("一括")
    let receipt = try await db.registerBatch(form, items: missing.results(in: after))
    let saved = try await db.scan(.materials).items
    #expect(missing.results(in: saved).isEmpty)
    #expect(latest.results(in: saved).map(\.tags) == ["個別", "一括"])
    _ = try tmp.file("素材/次.png")
    let next = try await db.scan(.materials).items
    #expect(latest.results(in: next).map(\.displayName) == ["次"])
    try await db.undoEdit(receipt)
    let restored = try await db.scan(.materials).items
    #expect(missing.results(in: restored).map(\.displayName) == ["次"])
    #expect(restored.first { $0.id == items[0].id }?.tags == "個別")
    #expect(restored.first { $0.id == items[1].id }?.tags == "")
}

@Test("同じ情報の再保存は履歴を作らず、変更のある素材だけを数えて取り消す")
func repeatedBatchInput() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp, count: 2)
    var form = Registration()
    form.add("風")
    form.posting = PostingPatch(id: "nc1")
    let first = try await db.registerBatch(form, items: [items[0]])
    let edited = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    await #expect(throws: RegistrationError.unchanged) { _ = try await db.registerBatch(form, items: [edited[0]]) }
    let second = try await db.registerBatch(form, items: edited)
    #expect(second.count == 1)
    try await db.undoEdit(second)
    #expect(try await db.scan(.materials).items.filter(InboxFilter.latest.matches) == edited)
    try await db.undoEdit(first)
    let undone = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    #expect(undone.allSatisfy { $0.tags.isEmpty && $0.acquired.isEmpty && $0.posting.ids.isEmpty })
}

@Test("個別に付けたタグと空白の補完欄だけなら、新着通知を消さず履歴も作らない")
func emptyBatchFields() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp, count: 1)
    try await db.edit([items[0].id], changes: [.tags: "雨"])
    let before = try await db.scan(.materials).items.filter(InboxFilter.latest.matches)
    #expect(before.first?.arrival?.notify == true)
    var form = Registration()
    form.add("雨")
    form.fields = [.acquired: "　", .source: " ", .author: "　", .note: " "]
    await #expect(throws: RegistrationError.unchanged) { _ = try await db.registerBatch(form, items: before) }
    #expect(try await db.scan(.materials).items.filter(InboxFilter.latest.matches) == before)
}

@Test("登録の同値タグは新規1件のみ、旧表記と履歴を残してUndo")
func registrationEquivalentTags() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, initial) = try await latestBatch(tmp, count: 2)
    try await db.edit([initial[0].id], changes:[.tags:"BGM, bgm, ＢＧＭ, two words"])
    let ids = Set(initial.map(\.id))
    let old = try await db.scan(.materials).items.filter { ids.contains($0.id) }
    var registration = Registration()
    registration.add("BGM bgm ＢＧＭ")
    registration.add("NEW new ＮＥＷ")
    #expect(registration.tags == ["BGM","NEW"])
    // 境界でも下書きの直接代入から同値タグが増えない。
    registration.tags += ["ｂｇｍ","new"]
    let receipt = try await db.registerBatch(registration, items:old)
    let saved = try await db.scan(.materials).items.filter { ids.contains($0.id) }
    #expect(saved[0].tagList == ["BGM","bgm","ＢＧＭ","two words","NEW"])
    #expect(saved[1].tagList == ["BGM","NEW"])
    #expect(try await db.recentTags(for:saved).filter { TagText.equivalent($0,"NEW") } == ["NEW"])
    try await db.undoEdit(receipt)
    let restored = try await db.scan(.materials).items.filter { ids.contains($0.id) }
    #expect(restored.map { $0.tags } == old.map { $0.tags })
}

@Test("解除済みの素材を含む配布セットに、出典と条件の一致する新着だけを追加できる")
func registrationWithUnregisteredMember() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, items) = try await latestBatch(tmp, count: 2)
    var form = Registration()
    form.grouped = true
    form.name = "音と絵"
    form.fields[.source] = "https://example.org/set"
    form.termsURL = "https://example.org/terms"
    _ = try await db.registerBatch(form, items: [items[0]])
    try FileManager.default.removeItem(at: items[0].file)
    let review = try await db.missingMaterials()
    try await db.unregisterMissingMaterials(review.items, confirmed: true)
    #expect(try await db.assets(in: .materials).allSatisfy { $0.id != items[0].id })
    var mismatch = form
    mismatch.fields[.source] = "https://example.org/other"
    await #expect(throws: LicenseError.duplicateSet) { _ = try await db.registerBatch(mismatch, items: [items[1]]) }
    _ = try await db.registerBatch(form, items: [items[1]])
    #expect(try await db.licenses().memberships == [items[0].id: form.name, items[1].id: form.name])
}
