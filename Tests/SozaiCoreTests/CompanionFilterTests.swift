import Foundation
@testable import SozaiCore
import Testing

private func filtered(_ filter: CompanionFilter, _ items: [Asset], active: [Int64: Int64] = [:]) -> [Asset] {
    var query = LibraryQuery()
    query.toggleCompanionFilter(filter)
    return query.results(in: items, activeVersions: active)
}

private func counts(_ filters: [CompanionFilter], _ items: [Asset], active: [Int64: Int64] = [:]) -> [Int] {
    var totals = SidebarCounts(items, activeVersions: active)
    let results = filters.map { totals.count(.companion($0), book: SearchBook()) }
    #expect(results == filters.map { filtered($0, items, active: active).count })
    return results
}

@Test("音声の付属のモック件数6/5/1、両方付きは各条件で1件、非音声・未確定・未接続をなしに数えない")
func audioCompanionFilters() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let wave = try tmp.file("assets/a.wav")
    try writeTestSound(wave, frames: 160)
    let root = wave.deletingLastPathComponent()
    for name in ["b","c","d","e","f","g","h"] { _ = try tmp.file("assets/\(name).wav") }
    for name in ["a","b","c","d","e","h"] { _ = try tmp.file("assets/\(name).txt") }
    for name in ["a","b","d","f","h"] { _ = try tmp.file("assets/\(name).lab") }
    _ = try tmp.file("assets/image.png")
    _ = try tmp.file("assets/parts.drt")
    var scope = LibraryFolders()
    try scope.choose(root, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let first = try await db.scan(.materials)
    let filters: [CompanionFilter] = [.txt,.lab,.none]
    #expect(counts(filters, first.items) == [6,5,1])
    #expect(filtered(.none, first.items).map(\.file.lastPathComponent) == ["g.wav"])
    var both = LibraryQuery()
    both.expression = "has:txt has:lab"
    #expect(both.results(in: first.items).count == 4)
    let a = try #require(first.items.first { $0.file.lastPathComponent == "a.wav" })
    _ = try await db.toggleFavorite(id: a.id)
    let favoriteItems = try await db.scan(.materials).items
    var favoriteQuery = LibraryQuery()
    favoriteQuery.expression = "file:a.wav is:star"
    favoriteQuery.toggleCompanionFilter(.txt)
    #expect(favoriteQuery.results(in: favoriteItems).map(\.id) == [a.id])
    favoriteQuery.toggleCompanionFilter(.none)
    #expect(favoriteQuery.results(in: favoriteItems).isEmpty)
    favoriteQuery.toggleCompanionFilter(.none)
    #expect(favoriteQuery.results(in: favoriteItems).map(\.id) == [a.id])
    let g = try #require(first.items.first { $0.file.lastPathComponent == "g.wav" })
    let text = try tmp.file("assets/g.txt")
    let added = try await db.scan(.materials)
    #expect(counts(filters, added.items) == [7,5,0])
    let target = try #require(added.items.first { $0.id == g.id }?.companions.first { $0.role == .txt }?.file)
    _ = try await db.setCompanion(id: g.id, role: .txt, choice: .selected(target))
    try FileManager.default.removeItem(at: text)
    let missing = try await db.scan(.materials)
    #expect(missing.items.first { $0.id == g.id }?.companions.first { $0.role == .txt }?.needsReview == true)
    #expect(counts(filters, missing.items) == [6,5,0])
    _ = try tmp.file("assets/g.txt")
    let restored = try await db.setCompanion(id: g.id, role: .txt, choice: .excluded)
    #expect(counts(filters, restored.items) == [6,5,1])
    _ = try tmp.file("assets/standalone.mp3")
    #expect(counts(filters, try await db.scan(.materials).items) == [6,5,2])
    let away = tmp.root.appending(path: "away")
    try FileManager.default.moveItem(at: root, to: away)
    let offline = try await db.scan(.materials)
    #expect(offline.state == .unavailable)
    #expect(counts(filters, offline.items) == [6,5,0])
    try FileManager.default.moveItem(at: away, to: root)
    #expect(counts(filters, try await db.scan(.materials).items) == [6,5,2])
    let external = try tmp.file("external/import.wav")
    try writeTestSound(external, frames: 160)
    let companion = try tmp.file("external/import.txt")
    let entry = try #require(try await db.prepareIntake([external]).first)
    #expect(try await db.accept(entry, includeCompanions: true) == .copied)
    #expect(counts(filters, try await db.scan(.materials).items) == [7,5,2])
    #expect(FileManager.default.fileExists(atPath: companion.path))
}

@Test("撮影映像のモック件数4/1/1から候補確定で5/1/0、関連解除・切断・再接続")
func footageCompanionFilters() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let first = try tmp.file("footage/A001.mp4")
    let root = first.deletingLastPathComponent()
    for n in 2...6 { _ = try tmp.file("footage/A00\(n).mp4") }
    for name in ["A001M01","A002","A003","A003M01","A005","A006"] { _ = try tmp.file("footage/\(name).XML") }
    var scope = LibraryFolders()
    try scope.choose(root, for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let initial = try await db.scan(.footage, analyzeFootage: false)
    let filters: [CompanionFilter] = [.xml,.none,.review]
    #expect(counts(filters, initial.items) == [4,1,1])
    let unresolved = try #require(filtered(.review, initial.items).first)
    #expect(unresolved.file.lastPathComponent == "A003.mp4")
    #expect(filtered(.none, initial.items).map(\.file.lastPathComponent) == ["A004.mp4"])
    let selected = try #require(unresolved.companions.first?.candidates.first)
    let resolved = try await db.setCompanion(id: unresolved.id, in: .footage, role: .xml, choice: .selected(selected))
    #expect(counts(filters, resolved.items) == [5,1,0])
    let excluded = try await db.setCompanion(id: unresolved.id, in: .footage, role: .xml, choice: .excluded)
    #expect(counts(filters, excluded.items) == [4,2,0])
    let away = tmp.root.appending(path: "away")
    try FileManager.default.moveItem(at: root, to: away)
    let offline = try await db.scan(.footage, analyzeFootage: false)
    #expect(offline.state == .unavailable)
    #expect(counts(filters, offline.items) == [4,0,2])
    try FileManager.default.moveItem(at: away, to: root)
    #expect(counts(filters, try await db.scan(.footage, analyzeFootage: false).items) == [4,2,0])
}

@Test("作品の選択中の版・付属共通ファイル・公開前要確認を分離し、保存検索と件数を更新")
func workCompanionFilters() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = try tmp.file("works/readme.txt").deletingLastPathComponent()
    let video = root.appending(path: "main.mov"), timeline = root.appending(path: "main.drt")
    let short = root.appending(path: "short.mov"), pending = root.appending(path: "pending.mov")
    let pendingDRT = root.appending(path: "pending.drt")
    let old = root.appending(path: "old.mov")
    let cover = try tmp.file("works/shared.png"), subtitle = try tmp.file("works/shared.srt")
    try await makeMovie(video, vertical: false)
    try await makeMovie(short, vertical: true)
    try await makeMovie(pending, vertical: true)
    try await makeMovie(old, vertical: false)
    try archiveFixture(timeline)
    try archiveFixture(pendingDRT)
    var scope = LibraryFolders()
    try scope.choose(root, for: .works)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    _ = try await db.detectExports {}
    let registered = try await db.scan(.works)
    let main = try #require(registered.items.first { $0.file.lastPathComponent == video.lastPathComponent })
    let pendingItem = try #require(registered.items.first { $0.file.lastPathComponent == pending.lastPathComponent })
    var info = WorkInfo(video: old)
    info.cover = cover
    info.subtitles = [subtitle]
    let oldID = try await db.saveWork(video: old, info: info)
    let shortID = try await db.saveVersion(work: main.id, video: short, name: "short", drt: nil)
    try archiveFixture(pendingDRT, xml: "<Sm2SequenceContainer>new</Sm2SequenceContainer>")
    let first = try await db.scan(.works)
    let filters: [CompanionFilter] = [.drt,.none,.review]
    #expect(counts(filters, first.items) == [1,1,1])
    #expect(filtered(.none, first.items).map(\.id) == [oldID])
    #expect(filtered(.review, first.items).map(\.id) == [pendingItem.id])
    #expect(counts(filters, first.items, active: [main.id:shortID]) == [0,2,1])
    var publication = LibraryQuery()
    publication.expression = "is:review"
    #expect(publication.results(in: first.items).count == 3)
    var q = LibraryQuery()
    q.toggleCompanionFilter(.drt)
    var book = SearchBook()
    let saved = try book.save(q, name: "完成版あり", in: .works)
    let reopened = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    var before = SidebarCounts(first.items)
    var switched = SidebarCounts(first.items, activeVersions: [main.id:shortID])
    #expect(before.count(.saved(saved), book: reopened) == 1)
    #expect(switched.count(.saved(saved), book: reopened) == 0)
    let away = tmp.root.appending(path: "away")
    try FileManager.default.moveItem(at: root, to: away)
    let offline = try await db.scan(.works)
    #expect(offline.state == .unavailable)
    #expect(counts(filters, offline.items) == [0,0,3])
    try FileManager.default.moveItem(at: away, to: root)
    #expect(counts(filters, try await db.scan(.works).items) == [1,1,1])
}

@Test("付属の条件・解除・チップ・保存式・既存の検索条件と左パネル設定を共通に保持")
func companionFilterControls() throws {
    #expect(CompanionFilter.allCases.filter { $0.available(in: .materials) } == [.txt,.lab,.none])
    #expect(CompanionFilter.allCases.filter { $0.available(in: .footage) } == [.xml,.none,.review])
    #expect(CompanionFilter.allCases.filter { $0.available(in: .works) } == [.drt,.none,.review])
    #expect(CompanionFilter.none.label(in: .works) == "動画のみ")
    var q = LibraryQuery()
    q.expression = "rain is:star (has:txt || tag:voice) -has:lab"
    q.toggleCompanionFilter(.txt)
    #expect(q.expression == "rain is:star (has:txt || tag:voice) -has:lab has:txt")
    #expect(q.companionFilters == [.txt])
    q.toggleCompanionFilter(.none)
    #expect(q.expression == "rain is:star (has:txt || tag:voice) -has:lab companion:none")
    #expect(q.companionFilters == [.none] && q.favoritesOnly)
    #expect(q.chips.last?.label == "companion:none")
    q.toggleCompanionFilter(.none)
    #expect(q.expression == "rain is:star (has:txt || tag:voice) -has:lab")
    q.expression = "has:txt has:lab type:audio"
    #expect(q.companionFilters == [.txt,.lab])
    q.toggleCompanionFilter(.txt)
    #expect(q.companionFilters == [.lab] && q.type == .audio)
    q.clearCompanionFilters()
    #expect(q.expression == "type:audio")
    q.expression = "companion:"
    #expect(q.completions(in: .footage) { SearchTags([]) }.map(\.label) == ["companion:none","companion:review"])
    #expect(q.completions(in: .materials) { SearchTags([]) }.map(\.label) == ["companion:none"])
    q.expression = "companion:review -is:review"
    #expect(q.problem == nil && q.companionFilters == [.review])
    let restored = try JSONDecoder().decode(LibraryQuery.self, from: JSONEncoder().encode(q))
    #expect(restored == q && restored.companionFilters == [.review])
    var layout = SidebarLayout()
    let existing: [SideItem] = [.library,.kinds,.searches]
    let movedGroup = layout.move(.searches, to: .library, among: existing)
    #expect(movedGroup)
    layout.hidden = [.kind(.image)]
    let old = try JSONDecoder().decode(SidebarLayout.self, from: JSONEncoder().encode(layout))
    #expect(old.arranged(existing + [.companions]) == [.searches,.library,.kinds,.companions])
    let rows: [SideItem] = [.companion(.xml),.companion(.none),.companion(.review)]
    let movedRow = layout.move(rows[2], to: rows[0], among: rows)
    #expect(movedRow)
    layout.hidden.insert(rows[1])
    let updated = try JSONDecoder().decode(SidebarLayout.self, from: JSONEncoder().encode(layout))
    #expect(updated.arranged(rows) == [rows[2],rows[0]])
    #expect(rows.allSatisfy { $0.parent == .companions })
}
