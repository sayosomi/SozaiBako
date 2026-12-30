import Foundation
@testable import SozaiCore
import Testing

private func speechQuery(_ expression: String) -> LibraryQuery {
    var query = LibraryQuery()
    query.expression = expression
    return query
}

private func names(_ expression: String, in items: [Asset]) -> Set<String> {
    let query = speechQuery(expression)
    #expect(query.problem == nil)
    return Set(query.results(in: items).map(\.file.lastPathComponent))
}

@Test("8件の音声のモックと同じ検索件数、本文だけの語・改行後・引用と既存条件の組合せ")
func speechSearchExpressions() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let first = try tmp.file("assets/a.wav")
    try writeTestSound(first, frames: 80)
    var scope = LibraryFolders()
    try scope.choose(first.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    // 最初の音声だけ 2 行目に「島へ」。同じ語を別素材のファイル名・メモに入れる。
    let fixtures: [(String, String?, Bool)] = [
        ("a", "朝の港\n島へ Ｓｏｆｔ ＲＡＩＮ", true),
        ("b", "潮風", true),
        ("c", "灯台の話", false),
        ("d", "海の色", true),
        ("e", "歩きましょう", false),
        ("f", nil, true),
        ("島へ", nil, false),
        ("h", "ありがとう", true)
    ]
    for (stem, body, lab) in fixtures {
        if stem != "a" { _ = try tmp.file("assets/\(stem).wav") }
        if let body {
            let file = try tmp.file("assets/\(stem).txt")
            try Data(body.utf8).write(to: file)
        }
        if lab {
            let file = try tmp.file("assets/\(stem).lab")
            try Data("LAB専用語".utf8).write(to: file)
        }
    }
    _ = try tmp.file("assets/無関係.txt")
    let unrelated = try tmp.file("assets/studio/readme.txt")
    try Data("無関係の本文".utf8).write(to: unrelated)
    let initial = try await db.scan(.materials)
    let a = try #require(initial.items.first { $0.file.lastPathComponent == "a.wav" })
    let b = try #require(initial.items.first { $0.file.lastPathComponent == "b.wav" })
    try await db.edit([a.id, b.id], changes: [.tags: "挨拶"])
    try await db.edit([b.id], changes: [.note: "島へ"])
    _ = try await db.toggleFavorite(id: a.id)
    let items = try await db.scan(.materials).items
    #expect(items.count == 8)
    #expect(names("speech:島へ", in: items) == ["a.wav"])
    #expect(names("島へ", in: items) == ["a.wav", "b.wav", "島へ.wav"])
    #expect(names("file:島へ", in: items) == ["島へ.wav"])
    #expect(names("memo:島へ", in: items) == ["b.wav"])
    #expect(names("tag:挨拶 speech:朝", in: items) == ["a.wav"])
    #expect(names("has:txt -has:lab", in: items) == ["c.wav", "e.wav"])
    #expect(names("has:txt has:lab", in: items) == ["a.wav", "b.wav", "d.wav", "h.wav"])
    #expect(names("has:lab -has:txt", in: items) == ["f.wav"])
    #expect(names("-has:txt -has:lab", in: items) == ["島へ.wav"])
    #expect(names("has:ＴＸＴ has:LaB -speech:朝", in: items) == ["b.wav", "d.wav", "h.wav"])
    #expect(names(#"speech:"soft rain""#, in: items) == ["a.wav"])
    #expect(names("speech:=\"朝の港\n島へ soft rain\"", in: items) == ["a.wav"])
    #expect(names(#"(speech:"soft rain" || speech:灯台) -has:lab"#, in: items) == ["c.wav"])
    #expect(names("speech:島へ || (tag:挨拶 -is:star)", in: items) == ["a.wav", "b.wav"])
    #expect(names("LAB専用語", in: items).isEmpty)
    #expect(names("speech:無関係", in: items).isEmpty)
    #expect(names("無関係の本文", in: items).isEmpty)
    #expect(names("file:txt", in: items).isEmpty)
    #expect(speechQuery("has:xml").problem != nil)
    #expect(speechQuery("has:speech").problem != nil)
}

@Test("新しい項目・有無の候補、チップ除去、保存式・件数と旧条件を保つ")
func speechSearchControls() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let wav = try tmp.file("assets/one.wav")
    let txt = try tmp.file("assets/one.txt")
    try Data("朝".utf8).write(to: txt)
    _ = try tmp.file("assets/two.wav")
    _ = try tmp.file("assets/two.lab")
    var scope = LibraryFolders()
    try scope.choose(wav.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let items = try await db.scan(.materials).items

    #expect(speechQuery("spe").completions { SearchTags(items) }.map(\.expression) == ["speech:"])
    #expect(speechQuery("spe").completions(in: .footage) { SearchTags(items) }.isEmpty)
    #expect(speechQuery("has:").completions { SearchTags(items) }.map(\.label).contains("has:txt"))
    #expect(speechQuery("has:").completions { SearchTags(items) }.map(\.label).contains("has:lab"))
    #expect(speechQuery("has:t").completions(in: .works) { SearchTags(items) }.map(\.label) == ["has:tag"])
    #expect(speechQuery("type:audio -has:l").completions { SearchTags(items) }.first?.expression == "type:audio -has:lab ")

    var q = speechQuery("has:txt (speech:朝 || tag:挨拶) -has:lab")
    #expect(q.chips.map(\.label) == ["has:txt", "speech:朝", "tag:挨拶", "-has:lab"])
    q.removeChip(2)
    #expect(q.expression == "has:txt speech:朝 -has:lab")
    q.type = .audio
    #expect(q.expression == "has:txt speech:朝 -has:lab type:audio")
    #expect(q.results(in: items).map(\.file.lastPathComponent) == ["one.wav"])
    var book = SearchBook()
    let id = try book.save(q, name: "朝のセリフ", in: .materials)
    let reopened = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    #expect(reopened.entry(id)?.query == q)
    var counts = SidebarCounts(items)
    #expect(counts.count(.saved(id), book: reopened) == 1)
    // 従来のメモ・タグ条件と新しい本文検索は独立している。
    #expect(names("has:memo || has:tag", in: items).isEmpty)
    #expect(names("memo:朝", in: items).isEmpty)
    #expect(names("speech:朝 -has:source", in: items) == ["one.wav"])
}

@Test("追加・更新・消失・関連解除・切断後に保存検索の本文と有無の件数を更新し、再検索はファイルを読まない")
func speechSearchLifecycle() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let wav = try tmp.file("assets/one.wav")
    var scope = LibraryFolders()
    let directory = wav.deletingLastPathComponent()
    try scope.choose(directory, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    _ = try tmp.file("assets/damaged.wav")
    let damaged = try tmp.file("assets/damaged.txt")
    try Data([0x81]).write(to: damaged)
    _ = try tmp.file("assets/empty.wav")
    let empty = try tmp.file("assets/empty.txt")
    try Data().write(to: empty)
    var book = SearchBook()
    let speechID = try book.save(speechQuery("speech:朝"), name: "本文", in: .materials)
    let txtID = try book.save(speechQuery("has:txt -has:lab"), name: "TXTのみ", in: .materials)
    let restored = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    func check(_ items: [Asset], speech: Int, txt: Int) {
        var counts = SidebarCounts(items)
        #expect(counts.count(.saved(speechID), book: restored) == speech)
        #expect(counts.count(.saved(txtID), book: restored) == txt)
    }
    let initial = try await db.scan(.materials)
    check(initial.items, speech: 0, txt: 2)
    #expect(names("has:txt", in: initial.items) == ["damaged.wav", "empty.wav"])
    #expect(names("speech:朝", in: initial.items).isEmpty)
    let txt = try tmp.file("assets/one.txt")
    try Data("最初\n朝".utf8).write(to: txt)
    let added = try await db.scan(.materials)
    let one = try #require(added.items.first { $0.file.lastPathComponent == "one.wav" })
    check(added.items, speech: 1, txt: 3)
    try await db.update(id: one.id, source: "", note: "手入力")
    // 元のファイルを書き替えた直後も検索はメモリ上の同じ走査結果だけを使う。
    try Data("夜".utf8).write(to: txt, options: .atomic)
    #expect(names("speech:朝", in: added.items) == ["one.wav"])
    #expect(names("speech:夜", in: added.items).isEmpty)
    let updated = try await db.scan(.materials)
    check(updated.items, speech: 0, txt: 3)
    #expect(names("speech:夜", in: updated.items) == ["one.wav"])
    #expect(names("memo:手入力", in: updated.items) == ["one.wav"])
    let excluded = try await db.setCompanion(id: one.id, role: .txt, choice: .excluded)
    check(excluded.items, speech: 0, txt: 2)
    #expect(names("speech:夜", in: excluded.items).isEmpty)
    #expect(names("夜", in: excluded.items).isEmpty)
    let reopened = try Catalog(locations: tmp.locations)
    check(try await reopened.scan(.materials).items, speech: 0, txt: 2)
    try Data("朝".utf8).write(to: txt)
    let relinked = try await reopened.setCompanion(id: one.id, role: .txt, choice: .automatic)
    check(relinked.items, speech: 1, txt: 3)
    _ = try tmp.file("assets/one.lab")
    check(try await reopened.scan(.materials).items, speech: 1, txt: 2)
    try FileManager.default.removeItem(at: txt)
    check(try await reopened.scan(.materials).items, speech: 0, txt: 2)
    _ = try tmp.file("assets/one.txt")
    try Data("朝".utf8).write(to: txt)
    check(try await reopened.scan(.materials).items, speech: 1, txt: 2)
    _ = try tmp.file("assets/standalone.lab")
    #expect(try await reopened.scan(.materials).items.count == 3)
    let away = tmp.root.appending(path: "away")
    try FileManager.default.moveItem(at: directory, to: away)
    let offline = try await reopened.scan(.materials)
    #expect(offline.state == .unavailable)
    check(offline.items, speech: 0, txt: 2)
    #expect(names("has:txt", in: offline.items) == ["one.wav", "damaged.wav", "empty.wav"])
    _ = try tmp.file("assets")
    let unreadable = try await reopened.scan(.materials)
    #expect(unreadable.state == .unreadable)
    check(unreadable.items, speech: 0, txt: 2)
    try FileManager.default.removeItem(at: directory)
    try FileManager.default.moveItem(at: away, to: directory)
    let connected = try await reopened.scan(.materials)
    check(connected.items, speech: 1, txt: 2)
    #expect(try Data(contentsOf: txt) == Data("朝".utf8))
}

@Test("候補が曖昧な実ファイルは本文にも有無にも数えず、明示指定後に一致する")
func ambiguousSpeechSearch() async throws {
    let tmp = TestStorage()
    let location = ProcessInfo.processInfo.environment["SOZAI_CASE_SENSITIVE_TEST_ROOT"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? tmp.root
    let root = location.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let manager = FileManager.default
    try manager.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? manager.removeItem(at: root); try? tmp.remove() }
    let body = root.appending(path: "voice.wav")
    let first = root.appending(path: "voice.txt")
    let second = root.appending(path: "voice.TXT")
    try Data("wave".utf8).write(to: body)
    try Data("朝".utf8).write(to: first)
    var scope = LibraryFolders()
    try scope.choose(root, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let scan = try await db.scan(.materials)
    let shown = try #require(scan.items.first)
    #expect(names("speech:朝 has:txt", in: scan.items) == ["voice.wav"])
    if manager.fileExists(atPath: second.path) {
        // 非区別ボリュームでも曖昧な候補だけを持つ検索行の判定を検証する。
        try #require(ProcessInfo.processInfo.environment["SOZAI_CASE_SENSITIVE_TEST_ROOT"] == nil)
        var item = shown
        item.companions = CompanionPolicy.audio.resolve(
            bodies: [shown.id: body], files: [first, second], choices: [:])[shown.id] ?? []
        item.speech = .notLinked
        #expect(item.companions.first { $0.role == .txt }?.needsReview == true)
        #expect(names("has:txt", in: [item]).isEmpty)
        #expect(names("speech:朝", in: [item]).isEmpty)
        return
    }
    try Data("夜".utf8).write(to: second)
    let ambiguous = try await db.scan(.materials)
    let current = try #require(ambiguous.items.first?.companions.first { $0.role == .txt })
    #expect(current.needsReview)
    #expect(names("has:txt", in: ambiguous.items).isEmpty)
    #expect(names("speech:朝 || speech:夜", in: ambiguous.items).isEmpty)
    let chosen = try #require(current.candidates.first { $0.lastPathComponent == "voice.TXT" })
    let resolved = try await db.setCompanion(id: shown.id, role: .txt, choice: .selected(chosen))
    #expect(names("has:txt speech:夜", in: resolved.items) == ["voice.wav"])
    #expect(names("speech:朝", in: resolved.items).isEmpty)
}
