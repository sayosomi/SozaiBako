import AppKit
import SozaiCore
import Testing

private func exampleRows(_ tmp: TestStorage) async throws -> [Asset] {
    let db = try Catalog(locations: tmp.locations)
    for name in ["風 1.wav", "写真 #2.png", "動画 3.mov", "花.png"] {
        try await db.register(tmp.file(name), in: .materials)
    }
    return try await db.assets(in: .materials)
}

@Test("範囲・個別の選び直しと、選択外の直接ドラッグや絞り込みの対象")
func mixedSelection() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let rows = try await exampleRows(tmp)
    var selection = AssetSelection()
    selection.select(rows[2].id, in: rows)
    selection.select(rows[0].id, in: rows, extend: true)
    #expect(selection.items(in: rows) == Array(rows.prefix(3)))
    selection.select(rows[1].id, in: rows, toggle: true)
    #expect(selection.files(from: rows[0], in: rows) == [rows[0].file, rows[2].file])
    #expect(selection.files(from: rows[3], in: rows) == [rows[3].file])
    #expect(selection.files(from: nil, in: Array(rows.suffix(2))) == [rows[2].file])
    #expect(selection.items(in: rows) == [rows[0], rows[2]])
    selection.select(rows[2].id, in: rows, toggle: true)
    selection.select(rows[0].id, in: rows, toggle: true)
    #expect(selection.items(in: rows).isEmpty)
    selection.select(rows[0].id, in: rows)
    selection.select(rows[3].id, in: rows, extend: true)
    selection.select(rows[1].id, in: rows, extend: true)
    #expect(selection.items(in: rows) == Array(rows.prefix(2)))
    #expect(selection.primary(in: selection.items(in: rows)) == rows[1])
}

@Test("単独・複数の全組み合わせで通常のファイルURLと一致し、欠落・リンク時は渡さない")
@MainActor
func dragPayloads() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let rows = try await exampleRows(tmp)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for mask in 1...7 {
        let files = (0..<3).filter { mask & (1 << $0) != 0 }.map { rows[$0].file }
        board.clearContents()
        let written = board.writeObjects(files.map { $0 as NSURL })
        try #require(written)
        let standard = board.pasteboardItems?.map { $0.string(forType: .fileURL) }
        board.clearContents()
        let payload = OriginalFiles.writers(for: files)
        let result = board.writeObjects(payload)
        try #require(result)
        let urls = board.pasteboardItems?.map { $0.string(forType: .fileURL) }
        #expect(urls == standard)
        #expect(urls == files.map { Optional($0.absoluteString) })
        #expect(board.pasteboardItems?.map { $0.string(forType: .URL) } == urls)
        let paths = board.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String]
        #expect(paths == files.map(\.path))
    }
    let files = rows.map(\.file)
    try FileManager.default.removeItem(at: files[0])
    #expect(OriginalFiles.writers(for: files).isEmpty)
    try FileManager.default.createSymbolicLink(at: files[0], withDestinationURL: files[1])
    #expect(OriginalFiles.writers(for: files).isEmpty)
}
