import AppKit
@testable import SozaiCore
import Testing

@Test("UTF-8、BOM、Shift_JIS、改行、空、未知の文字コードを区別する")
func speechDecoding() throws {
    let text = "朝の港へ。\r\n次の行です。\n末尾\n"
    let utf8 = Data(text.utf8)
    #expect(SpeechContent.decode(utf8) == .text(text))
    #expect(SpeechContent.decode(Data([0xef, 0xbb, 0xbf]) + utf8) == .text(text))
    let sjis = try #require(text.data(using: .shiftJIS))
    #expect(SpeechContent.decode(sjis) == .text(text))
    #expect(SpeechContent.decode(utf8).excerpt == "朝の港へ。")
    #expect(SpeechContent.decode(Data()) == .empty)
    #expect(SpeechContent.decode(Data([0xef, 0xbb, 0xbf])) == .empty)
    #expect(SpeechContent.decode(Data([0x81])) == .unknownEncoding)
    #expect(SpeechContent.decode(Data([0xef, 0xbb, 0xbf, 0x81])) == .unknownEncoding)
    #expect(SpeechContent.decode(Data([0, 0x61])) == .unknownEncoding)
    let long = "冒頭\n" + String(repeating: "長文", count: 12_000) + "\n"
    #expect(SpeechContent.decode(Data(long.utf8)).body == long)
    #expect(SpeechContent.decode(Data(long.utf8)).excerpt == "冒頭")
}

@Test("プレーンテキストのみ改行を保ってコピーし、本文のない全状態は既存クリップボードを保つ")
@MainActor
func speechClipboard() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let original = "残す"
    board.clearContents()
    try #require(board.setString(original, forType: .string))
    let count = board.changeCount
    for status: SpeechContent in [.notLinked, .empty, .unavailable, .unreadable, .unknownEncoding] {
        #expect(!status.copy(to: board))
        #expect(board.changeCount == count)
        #expect(board.string(forType: .string) == original)
    }
    let value = "一行目\r\n二行目\n"
    #expect(SpeechContent.text(value).copy(to: board))
    #expect(board.string(forType: .string) == value)
    #expect(board.pasteboardItems?.count == 1)
    #expect(board.pasteboardItems?.first?.types == [.string])
}

@Test("走査結果の各音声が本文を保持し、更新・関連解除・切断時の古い表示をコピーしない")
func speechSnapshots() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let wav = try tmp.file("assets/a.wav"), other = try tmp.file("assets/b.wav")
    try writeTestSound(wav, frames: 160)
    try writeTestSound(other, frames: 160)
    _ = try tmp.file("assets/c.wav")
    let txt = try tmp.file("assets/a.txt"), second = try tmp.file("assets/b.txt")
    _ = try tmp.file("assets/b.lab")
    let a = "一番\n次の行\n", b = "二番"
    try Data(a.utf8).write(to: txt)
    try #require(b.data(using: .shiftJIS)).write(to: second)
    let root = wav.deletingLastPathComponent()
    var scope = LibraryFolders()
    try scope.choose(root, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let first = try await db.scan(.materials)
    let one = try #require(first.items.first { $0.file.lastPathComponent == "a.wav" })
    let two = try #require(first.items.first { $0.file.lastPathComponent == "b.wav" })
    let three = try #require(first.items.first { $0.file.lastPathComponent == "c.wav" })
    #expect(one.speech.body == a)
    #expect(two.speech.body == b)
    #expect(three.speech == .notLinked)
    #expect(one.companions.filter { $0.file != nil }.map(\.role) == [.txt])
    #expect(two.companions.filter { $0.file != nil }.map(\.role) == [.txt, .lab])
    #expect(try await db.verifiedSpeech(from: one) == .text(a))
    #expect(try await db.verifiedSpeech(from: two) == .text(b))
    // No speech text is persisted to the asset's hand-written fields.
    try await db.update(id: one.id, source: "", note: "手入力")
    #expect(try await db.assets(in: .materials).first { $0.id == one.id }?.speech == .notLinked)
    #expect(try await db.assets(in: .materials).first { $0.id == one.id }?.note == "手入力")
    // Replace the TXT before the watcher has a chance to refresh; do not copy stale display.
    try Data("更新後".utf8).write(to: txt, options: .atomic)
    #expect(try await db.verifiedSpeech(from: one) == nil)
    let updated = try #require(try await db.scan(.materials).items.first { $0.id == one.id })
    #expect(updated.speech.body == "更新後")
    #expect(updated.note == "手入力")
    #expect(try await db.verifiedSpeech(from: updated) == .text("更新後"))
    let excluded = try #require(try await db.setCompanion(id: one.id, role: .txt, choice: .excluded).items.first { $0.id == one.id })
    #expect(excluded.speech == .notLinked)
    #expect(try await db.verifiedSpeech(from: updated) == nil)
    #expect(try Data(contentsOf: txt) == Data("更新後".utf8))
    let restored = try #require(try await db.setCompanion(id: one.id, role: .txt, choice: .automatic).items.first { $0.id == one.id })
    #expect(restored.speech.body == "更新後")
    try Data().write(to: txt)
    let empty = try #require(try await db.scan(.materials).items.first { $0.id == one.id })
    #expect(empty.speech == .empty)
    #expect(empty.companions.first { $0.role == .txt }?.file != nil)
    try Data([0x81]).write(to: txt)
    let damaged = try #require(try await db.scan(.materials).items.first { $0.id == one.id })
    #expect(damaged.speech == .unknownEncoding)
    #expect(damaged.companions.first { $0.role == .txt }?.file != nil)
    try Data(a.utf8).write(to: txt)
    let current = try #require(try await db.scan(.materials).items.first { $0.id == one.id })
    let off = tmp.root.appending(path: "off")
    try FileManager.default.moveItem(at: root, to: off)
    #expect(try await db.verifiedSpeech(from: current) == nil)
    let unavailable = try #require(try await db.scan(.materials).items.first { $0.id == one.id })
    #expect(unavailable.speech == .unavailable)
    _ = try tmp.file("assets")
    let unreadable = try #require(try await db.scan(.materials).items.first { $0.id == one.id })
    #expect(unreadable.speech == .unreadable)
    try FileManager.default.removeItem(at: root)
    try FileManager.default.moveItem(at: off, to: root)
    let again = try #require(try await db.scan(.materials).items.first { $0.id == one.id })
    #expect(again.speech.body == a && again.note == "手入力")
    #expect(try Data(contentsOf: txt) == Data(a.utf8))
}

@Test("欠落・ディレクトリ・リンクに差し替わった付属の本文を読まない")
func invalidSpeechFiles() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let file = try tmp.file("read.txt")
    let canonical = try #require(file.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
    let actual = URL(fileURLWithPath: canonical, isDirectory: false)
    let unrelated = try tmp.file("other.txt")
    #expect(SpeechContent.read(actual, state: .ready) == .text("original"))
    try FileManager.default.removeItem(at: file)
    #expect(SpeechContent.read(actual, state: .ready) == .unreadable)
    try FileManager.default.createSymbolicLink(at: file, withDestinationURL: unrelated)
    #expect(SpeechContent.read(actual, state: .ready) == .unreadable)
    try FileManager.default.removeItem(at: file)
    try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
    #expect(SpeechContent.read(actual, state: .ready) == .unreadable)
}
