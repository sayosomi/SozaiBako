import Foundation
@testable import SozaiCore
import Testing

@Test("解像度を記録していない旧台帳は初回接続で補い、回転・差し替え・切断後もメモと印を保持する")
func resolutionUpgrade() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("撮影/仮").deletingLastPathComponent()
    let movie = folder.appending(path: "01.mov")
    try await makeMovie(movie, vertical: true)
    var folders = LibraryFolders()
    try folders.choose(folder, for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let initial = try await db.scan(.footage).items
    let item = try #require(initial.first)
    let portrait = VideoResolution(width: 160, height: 320)
    #expect(item.take?.resolution == portrait)
    var old = try #require(item.take)
    old.resolution = nil
    let data = try JSONEncoder().encode(old)
    #expect(!String(decoding: data, as: UTF8.self).contains("resolution"))
    try await db.saveTakes([item.id: old], metadataOnly: true)
    var label = TakeLabel()
    label.note = "グループ"
    try await db.updateGroup([item.id], label: label)
    try await db.edit([item.id], changes: [.note: "個別"])
    try await db.toggleRejected(id: item.id)
    let away = tmp.root.appending(path: "切断")
    try FileManager.default.moveItem(at: folder, to: away)
    let next = try Catalog(locations: tmp.locations)
    let offline = try await next.scan(.footage)
    #expect(offline.state == .unavailable)
    #expect(offline.items.first?.take?.resolution == nil)
    try FileManager.default.moveItem(at: away, to: folder)
    let restored = try await next.scan(.footage)
    #expect(restored.items.first?.take?.resolution == portrait)
    try FileManager.default.moveItem(at: folder, to: away)
    let cached = try await next.scan(.footage)
    #expect(cached.items.first?.take?.resolution == portrait)
    try FileManager.default.moveItem(at: away, to: folder)
    try FileManager.default.removeItem(at: movie)
    try await makeMovie(movie, vertical: false, frames: 4)
    let updated = try await next.scan(.footage).items
    let replacement = try #require(updated.first)
    #expect(replacement.id == item.id)
    #expect(replacement.take?.resolution == VideoResolution(width: 320, height: 160))
    #expect(replacement.note == "個別")
    #expect(replacement.take?.label == label)
    #expect(replacement.take?.rejected == true)
    try Data("broken".utf8).write(to: movie)
    let broken = try await next.scan(.footage)
    #expect(broken.items.first?.take?.resolution == nil)
    #expect(broken.items.first?.take?.rejected == true)
}

@Test("総画素数の昇降順と向き別の複数指定、同値・不明・長さ・選択・保存を確認")
func resolutionFilter() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let hd = VideoResolution(width: 1280, height: 720)
    let fhd = VideoResolution(width: 1920, height: 1080)
    let portrait = VideoResolution(width: 1080, height: 1920)
    let uhd = VideoResolution(width: 3840, height: 2160)
    let dimensions: [VideoResolution?] = [nil, portrait, hd, fhd, uhd, nil]
    for i in dimensions.indices {
        try await db.register(tmp.file("撮影/\(i).mov"), in: .footage)
    }
    var items = try await db.assets(in: .footage).sorted { $0.filename < $1.filename }
    for i in items.indices {
        items[i].take = TakeInfo(recorded: nil, duration: Double(i + 1), resolution: dimensions[i],
                                 modified: nil, bytes: 0)
    }
    var q = LibraryQuery()
    func indices() -> [Int] { q.results(in: items).compactMap { Int($0.filename.prefix(1)) } }
    q.sort = .highest
    #expect(!q.needsDuration)
    #expect(indices() == [4, 1, 3, 2, 0, 5])
    q.sort = .lowest
    #expect(indices() == [2, 1, 3, 4, 0, 5])
    q.toggleSize(portrait)
    q.toggleSize(uhd)
    #expect(indices() == [1, 4])
    var selection = AssetSelection()
    selection.selectGroup(items)
    #expect(selection.files(from: nil, in: q.results(in: items)) == [items[1].file, items[4].file])
    q.shorterThan = 5
    #expect(indices() == [1])
    let options = q.sizeOptions(in: items)
    #expect(options.map(\.size) == [uhd, fhd, portrait, hd, .unknown])
    #expect(options.map(\.count) == [0, 1, 1, 1, 1])
    #expect(q.sizeOptions(in: []).map(\.size) == [uhd, portrait])
    var book = SearchBook()
    let id = try book.save(q, name: "映像", in: .footage)
    let saved = try JSONDecoder().decode(SearchBook.self, from: JSONEncoder().encode(book))
    #expect(saved.entry(id)?.query == q)
    q.toggleSize(portrait)
    q.toggleSize(uhd)
    #expect(q.resolutions == nil)
    q.toggleSize(.unknown)
    #expect(indices() == [0])
    q = LibraryQuery()
    for keyword in ["1920x1080", "1920×1080", "１９２０Ｘ１０８０", "1920 × 1080"] {
        q.text = keyword
        #expect(indices() == [3])
    }
    #expect(LibrarySort.options(in: .materials) == [.shortest, .longest])
    #expect(LibrarySort.options(in: .works) == [.shortest, .longest])
}
