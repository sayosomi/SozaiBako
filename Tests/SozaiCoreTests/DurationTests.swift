import Foundation
@testable import SozaiCore
import Testing

@Test("秒・分秒・全角・片側指定に対応し、逆転・不正な範囲を拒否")
func lengthInput() {
    #expect(LengthRange(" .5 ", "１：３０．５") == LengthRange(lower: 0.5, upper: 90.5))
    #expect(LengthRange("", "０．５") == LengthRange(upper: 0.5))
    #expect(LengthRange("1:00", "") == LengthRange(lower: 60))
    #expect(LengthRange("", "") == LengthRange())
    for bad in ["1:60", "0", "-0.5", "1:2:3", "NaN", "00:", "1..5", "inf"] {
        #expect(LengthRange("", bad) == nil)
    }
    #expect(LengthRange("0.5", "0.5") == nil)
    #expect(LengthRange("1:10", "59") == nil)
    #expect(MediaTime.input(0.25) == "0.25")
}

@Test("音声・動画の長さを読み、差し替えや削除後に古い時間を使わない")
func readLengths() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let audio = try tmp.file("a.wav")
    try writeTestSound(audio, frames: 4000)
    let movie = audio.deletingLastPathComponent().appending(path: "b.mov")
    try await makeMovie(movie, vertical: true)
    let reader = DurationReader()
    let files: [Int64: URL] = [1: audio, 2: movie, 3: try tmp.file("bad.mov"), 4: try tmp.file("c.png")]
    let lengths = try await reader.read(files)
    #expect(lengths == [1: 0.25, 2: 0.25])
    try FileManager.default.removeItem(at: movie)
    try writeTestSound(audio, frames: 32000)
    let revised = try await reader.read(files)
    #expect(revised == [1: 2])
}

@Test("下限を含み上限を除外し、同じ長さは標準順、不明は昇降順とも末尾にする")
func lengthQuery() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    var ids: [Int64] = []
    for name in ["a.png", "b.mov", "c.wav", "d.wav", "e.mov", "f.wav"] {
        let id = try await db.register(tmp.file(name), in: .materials)
        ids.append(id)
    }
    let items = try await db.assets(in: .materials).sorted { $0.filename < $1.filename }
    try #require(items.count == ids.count)
    let lengths: [Int64: Double] = [ids[1]: 2, ids[2]: 0.25, ids[3]: 2, ids[5]: 0.5]
    var q = LibraryQuery()
    func matches() -> [String] { q.results(in: items, durations: lengths).map(\.filename) }
    q.sort = .shortest
    #expect(matches() == ["c.wav", "f.wav", "b.mov", "d.wav", "a.png", "e.mov"])
    q.sort = .longest
    #expect(matches() == ["b.mov", "d.wav", "f.wav", "c.wav", "a.png", "e.mov"])
    var selection = AssetSelection()
    selection.selectGroup(items)
    let ordered = q.results(in: items, durations: lengths)
    #expect(selection.files(from: nil, in: ordered) == ordered.map(\.file))
    q.lengthRange = LengthRange(lower: 0.5, upper: 3)
    q.type = .audio
    #expect(matches() == ["d.wav", "f.wav"])
    var book = SearchBook()
    let id = try book.save(q, name: "音", in: .materials)
    var counts = SidebarCounts(items, durations: lengths)
    #expect(counts.count(.saved(id), book: book) == 2)
    let saved = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    #expect(saved.entry(id)?.query == q)
    q.shorterThan = 2
    #expect(matches() == ["f.wav"])
    q = LibraryQuery()
    #expect(matches() == items.map(\.filename))
}

@Test("従来の整数秒の保存条件は上限として読み込む")
func oldLength() throws {
    let json = #"{"text":"","favoritesOnly":false,"missingSource":false,"shorterThan":15}"#
    let q = try JSONDecoder().decode(LibraryQuery.self, from: Data(json.utf8))
    #expect(q.lengthRange == LengthRange(upper: 15))
    #expect(q.sort == nil)
}
