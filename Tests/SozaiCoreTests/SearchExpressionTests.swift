import Foundation
@testable import SozaiCore
import Testing

private func search(_ expression: String) -> LibraryQuery {
    var query = LibraryQuery()
    query.expression = expression
    return query
}

@Test("論理式を項目ごとに評価し、横断検索・部分一致・タグ単位の完全一致を区別する")
func searchExpressions() async throws {
    let sample = TestStorage()
    defer { try? sample.remove() }
    let db = try Catalog(locations: sample.locations)
    let a = try await db.register(sample.file("雨音/Rain Forest-01.WAV"), in: .materials)
    let b = try await db.register(sample.file("風.wav"), in: .materials)
    let c = try await db.register(sample.file("雨.png"), in: .materials)
    let d = try await db.register(sample.file("雨音/雨.wav"), in: .materials)
    try await db.edit([a], changes: [.title: "小雨", .tags: "雨, 環境音, Soft Rain", .author: "テスト",
                                     .source: "https://example.invalid/a", .acquired: "2026-02-28"])
    try await db.edit([b], changes: [.tags: "風, 雷, 音", .note: "雨と風"])
    try await db.edit([c], changes: [.tags: "雨, 風景", .note: "音"])
    try await db.edit([d], changes: [.tags: "風, 雷雨, ＢＧＭ", .acquired: "2026-03-01"])
    try await db.toggleFavorite(id: b)
    let items = try await db.assets(in: .materials)
    let lengths = [a: 2.99, b: 1, d: 3]
    func ids(_ expression: String) -> [Int64] {
        let query = search(expression)
        #expect(query.problem == nil)
        return query.results(in: items, durations: lengths).map(\.id)
    }
    #expect(ids("type:audio (tag:雨 || tag:風) -tag:=雷 duration:<3s") == [a])
    #expect(ids("tag:=雨||tag:=風&&is:star") == [a, b, c])
    #expect(ids("(tag:=雨||tag:=風) && is:star") == [b])
    #expect(ids("-(is:star || type:image) -tag:=雨") == [d])
    #expect(ids("tag:音") == [a, b])
    #expect(ids("tag:=音") == [b])
    #expect(ids("tag:=bgm") == [d])
    #expect(ids(#"tag:="soft rain" "Rain Forest""#) == [a])
    // d も「音声」とファイル名の「雨」で一致する。
    #expect(ids("音　雨") == [a, b, c, d])
    #expect(ids("name:小雨 file:forest-01 ext:wav path:雨音 author:テス source:example") == [a])
    #expect(ids("ext:wa") == [])
    #expect(ids("memo:風 -has:source has:tag") == [b])
    #expect(ids("date:2026-02") == [a])
    #expect(ids("date:>=2026-03-01") == [d])
    #expect(ids("date:<2026-03") == [a])
    #expect(ids("duration:1s..3s") == [a, b])
    #expect(ids("duration:>=0:03") == [d])
    #expect(ids("#雨") == [])
    #expect(ids("https://example.invalid/a") == [a])
}

@Test("パネルで OR 全体を絞り、チップで特定の枝だけを外せる")
func expressionEdits() {
    var q = search("tag:雨 || (tag:風 && -tag:=雷)")
    q.type = .audio
    #expect(q.expression == "(tag:雨 || tag:風 -tag:=雷) type:audio")
    q.type = .image
    #expect(q.expression == "(tag:雨 || tag:風 -tag:=雷) type:image")
    q.removeChip(1)
    #expect(q.expression == "(tag:雨 || -tag:=雷) type:image")
    q.removeChip(1)
    #expect(q.expression == "tag:雨 type:image")
    q.removeChip(1)
    #expect(q.type == nil && q.expression == "tag:雨")
    q.expression = "雨 -(音 || 雨) 風"
    q.removeChip(2)
    #expect(q.expression == "雨 -音 風")
    q.removeChip(1)
    #expect(q.expression == "雨 風")
    q.expression = "is:star || is:latest"
    #expect(q.filtersInbox && q.inbox == nil)
    q.expression = "type:audio || type:video"
    #expect(q.type == nil)
    q.favoritesOnly = true
    #expect(q.expression == "(type:audio || type:video) is:star")
    q.expression = "type:audio is:star -has:source is:latest is:unused duration:1m..3m is:unchecked"
    #expect(q.type == .audio && q.favoritesOnly && q.missingSource && q.inbox == .latest)
    #expect(q.usage == .unused && q.needsLicense == true && q.lengthRange == LengthRange(lower: 60, upper: 180))
    q.lengthRange = LengthRange(upper: 0.5)
    #expect(q.expression.hasSuffix("duration:<0.5s"))
    q.expression = "is:review platform:niconico"
    #expect(q.workFilter == .review && q.uncheckedPlatform == .niconico)
    q.expression = "-is:ng (resolution:1920x1080 || resolution:unknown)"
    #expect(q.takeMark == .excludingRejected && q.selectedSizes.map(\.width) == [1920, 0])
    q.toggleSize(.unknown)
    #expect(q.expression == "-is:ng resolution:1920x1080")
}

@Test("入力中のエラーと深すぎる入れ子を保存せず、正常な式は旧版の検索語と区別する")
func expressionStorage() async throws {
    var book = SearchBook()
    for bad in ["x ||", "&& 風", "tag:", "()", "(雨", "x)", "x -", "tag:\"音", "type:rain",
                "date:2026-02-29", "duration:3s..1s", "count:>=x", "size:NaN", "wrong:音",
                String(repeating: "-", count: 1000) + "a"] {
        let q = search(bad)
        #expect(q.problem != nil)
        #expect(throws: SearchError.invalid) { try book.save(q, name: bad, in: .materials) }
    }
    let sample = TestStorage()
    defer { try? sample.remove() }
    let db = try Catalog(locations: sample.locations)
    let a = try await db.register(sample.file("-take.wav"), in: .materials)
    let b = try await db.register(sample.file("other.wav"), in: .materials)
    try await db.edit([a, b], changes: [.note: "tag:雨 (朝)"])
    let items = try await db.assets(in: .materials)
    let json = #"{"text":"-take tag:雨 (朝)","type":"audio","favoritesOnly":false,"missingSource":false}"#
    let old = try JSONDecoder().decode(LibraryQuery.self, from: Data(json.utf8))
    #expect(old.results(in: items).map(\.id) == [a])
    let q = search("tag:雨 || (duration:<3s -is:star)")
    #expect(q.needsDuration)
    let id = try book.save(q, name: "短い音", in: .materials)
    let saved = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    #expect(saved.entry(id)?.query.expression == "tag:雨 || (duration:<3s -is:star)")
    var counts = SidebarCounts(items, durations: [a: 1, b: 3])
    #expect(counts.count(.saved(id), book: saved) == 1)
}

@Test("タグ候補の件数と引用を保ち、除外と完全一致の入力を補う")
func searchTagCompletion() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.wav"), in: .materials)
    let b = try await db.register(tmp.file("b.wav"), in: .materials)
    try await db.edit([a, b], changes: [.tags: "Soft Rain, 雨"])
    let items = try await db.assets(in: .materials)
    let options = search("type:audio -tag:=ra").completions { SearchTags(items) }
    #expect(options.first?.label == #"tag:="Soft Rain"  2件"#)
    #expect(options.first?.expression == #"type:audio -tag:="Soft Rain" "#)
    #expect(search("ty").completions { SearchTags([]) }.first?.expression == "type:")
    #expect(search("type:au").completions { SearchTags([]) }.first?.expression == "type:audio ")
}

@Test("ファイルサイズと回転した映像の縦横を必要なときに読み、未知の寸法と区別する")
func fileConditions() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let file = try tmp.file("clip.mov")
    try FileManager.default.removeItem(at: file)
    try await makeMovie(file, vertical: true)
    let a = try await db.register(file, in: .materials)
    let b = try await db.register(tmp.file("bad.png"), in: .materials)
    let items = try await db.assets(in: .materials)
    let info = try await SearchFileInfo.read(Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.file) }), dimensions: true)
    let q = search("size:>8B (width:>=160 && height:320 || resolution:4K)")
    #expect(q.needsDimensions && q.needsBytes)
    #expect(q.results(in: items, files: info).map(\.id) == [a])
    #expect(search("size:0.008KB resolution:unknown").results(in: items, files: info).map(\.id) == [b])
}

@Test("解像度の貼り付けは1条件にまとめ、ファイル名やメモの文字を変えない")
func resolutionLiterals() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("clip1920×1080.mov"), in: .footage)
    try await db.edit([a], changes: [.note: "test 1920 × 1080"])
    var items = try await db.assets(in: .footage)
    items[0].take = TakeInfo(recorded: nil, duration: 2, resolution: VideoResolution(width: 1920, height: 1080),
                             modified: nil, bytes: 0)
    for phrase in ["file:=clip1920×1080.mov", #"memo:="test 1920 × 1080""#, #""test 1920 × 1080""#] {
        #expect(search(phrase).results(in: items).map(\.id) == [a])
    }
    var query = search("1920 × 1080 -is:ng")
    #expect(query.results(in: items).map(\.id) == [a])
    #expect(query.chips.map(\.label) == ["1920 × 1080", "-is:ng"])
    query.removeChip(0)
    #expect(query.expression == "-is:ng")
}

@Test("履歴欄の検索語は記号も文字として扱い、状態は対象画面だけで一致する")
func literalWordsAndLibraryStates() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let clip = try await db.register(tmp.file("-take.wav"), in: .materials)
    try await db.register(tmp.file("other.wav"), in: .materials)
    try await db.edit([clip], changes: [.note: "tag:雨 (朝)"])
    let items = try await db.assets(in: .materials)
    var query = LibraryQuery()
    query.text = "-take"
    #expect(query.results(in: items).map(\.id) == [clip])
    query.text = "-take tag:雨 (朝)"
    #expect(query.results(in: items).map(\.id) == [clip])
    #expect(search("is:candidate").results(in: items).isEmpty)
    let partial = search("is:cand")
    #expect(partial.completions(in: .materials) { SearchTags([]) }.isEmpty)
    #expect(partial.completions(in: .works) { SearchTags([]) }.map(\.label) == ["is:candidate"])
    let video = try await db.register(tmp.file("candidate.mov"), in: .works)
    let videos = try await db.assets(in: .works)
    #expect(search("is:candidate").results(in: videos).map(\.id) == [video])
    #expect(search("is:candidate is:unused").results(in: videos).isEmpty)
    #expect(search("is:candidate is:unchecked").results(in: videos).isEmpty)
}

@Test("未入力の項目は個別に選択でき、OR の枝や付属の除外、保存した検索を壊さない")
func missingMaterialFields() throws {
    var query = search("(type:image || type:audio) -has:txt -has:memo")
    query.setMissing(.tag, true)
    query.missingSource = true
    #expect(query.missingFields == [.memo, .tag, .source])
    #expect(query.expression == "(type:image || type:audio) -has:txt -has:memo -has:source -has:tag")
    query.setMissing(.memo, false)
    query.missingSource = false
    #expect(query.expression == "(type:image || type:audio) -has:txt -has:tag")
    let restored = try JSONDecoder().decode(LibraryQuery.self, from: JSONEncoder().encode(query))
    #expect(restored == query && restored.missingFields == [.tag])
    query.expression = "-has:source || -has:author"
    #expect(query.missingFields.isEmpty)
    query.setMissing(.date, true)
    #expect(query.expression == "(-has:source || -has:author) -has:date")
    query.removeChip(2)
    #expect(query.expression == "-has:source || -has:author")
}

@Test("各項目の未入力は素材の値で判定。ファイル名の代用、空白だけの表記文、登録済みの他項目を無視する")
func materialFieldValues() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    let c = try await db.register(tmp.file("c.png"), in: .materials)
    try await db.edit([a], changes: [.source: "https://example.invalid/a", .tags: "花"])
    try await db.edit([b], changes: [.author: "作者", .tags: "草", .acquired: "2026-02-03"])
    try await db.edit([c], changes: [.title: "絵", .note: "メモ", .acquired: "2026-01-01"])
    let before = try await db.assets(in: .materials)
    let posting = [PostingChange(asset: before[0], patch: PostingPatch(id: "nc1", wording: "　 ")),
                   PostingChange(asset: before[1], patch: PostingPatch(wording: "表記")),
                   PostingChange(asset: before[2], patch: PostingPatch(id: "nc2", wording: "表記"))]
    _ = try await db.applyInfo([], posting: posting)
    let items = try await db.assets(in: .materials)
    let checks: [(MaterialField, String, [Int64])] = [
        (.source, "-has:source", [b,c]), (.author, "-has:author", [a,c]),
        (.tag, "-has:tag", [c]), (.date, "-has:date", [a]),
        (.memo, "-has:memo", [a,b]), (.title, "-has:title", [a,b]),
        (.niconico, "-has:niconico", [b]), (.credit, "-has:credit", [a])
    ]
    let options = search("-has:").completions { SearchTags([]) }.map(\.expression)
    for (field, expression, expected) in checks {
        var query = LibraryQuery()
        query.setMissing(field, true)
        #expect(query.expression == expression)
        #expect(options.contains(expression + " "))
        #expect(query.results(in: items).map(\.id) == expected)
    }
}
