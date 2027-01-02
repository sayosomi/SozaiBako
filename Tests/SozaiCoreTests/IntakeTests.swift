import Foundation
@testable import SozaiCore
import Testing

private func inbox(_ tmp: TestStorage) async throws -> Catalog {
    var folders = LibraryFolders()
    let take = try tmp.file("保管/撮影/movie.mov")
    try folders.choose(take.deletingLastPathComponent().deletingLastPathComponent(), for: .materials)
    try folders.choose(take.deletingLastPathComponent(), for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    return db
}

@Test("フォルダ構造・README・コピー元を保ち、再走査や再起動でも重複しない")
func copySet() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try await inbox(tmp)
    let source = try tmp.file("受取/セット/差分/絵.png")
    let readme = try tmp.file("受取/セット/README.txt")
    let folder = readme.deletingLastPathComponent()
    let copied = try await db.accept(folder)
    #expect(copied == .copied)
    let first = try await db.scan(.materials)
    let picture = try #require(first.items.first)
    #expect(first.items.count == 1)
    #expect(picture.file.path.hasSuffix("/保管/セット/差分/絵.png"))
    for url in [source, readme, picture.file, tmp.root.appending(path: "保管/セット/README.txt")] {
        #expect(try Data(contentsOf: url) == Data("original".utf8))
    }
    let again = try await db.accept(picture.file)
    #expect(again == .existing)
    let same = try await db.scan(.materials)
    #expect(same.items == first.items)
    let conflict = try await db.accept(folder)
    #expect(conflict == .collision)
    _ = try tmp.file("保管/追加.wav")
    let reopen = try Catalog(locations: tmp.locations)
    let found = try await reopen.scan(.materials)
    #expect(found.items.map(\.file.lastPathComponent) == ["絵.png", "追加.wav"])
}

@Test("同名の一致・不一致を区別し、入れ子の録画や自分自身のコピーを拒否する")
func noReplacement() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try await inbox(tmp)
    let original = try tmp.file("別/声.wav")
    let existing = try tmp.file("保管/声.wav")
    let same = try await db.accept(original)
    #expect(same == .existing)
    try Data("changed".utf8).write(to: original)
    let conflict = try await db.accept(original)
    #expect(conflict == .collision)
    #expect(try Data(contentsOf: existing) == Data("original".utf8))
    #expect(try Data(contentsOf: original) == Data("changed".utf8))
    let take = tmp.root.appending(path: "保管/撮影/movie.mov")
    await #expect(throws: IntakeError.separateLibrary) { try await db.accept(take) }
    await #expect(throws: IntakeError.recursiveCopy) { try await db.accept(tmp.root) }
    let link = tmp.root.appending(path: "fake.wav")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: existing)
    await #expect(throws: IntakeError.unsupported) { try await db.accept(link) }
}

@Test("途中で失敗したコピーは残さず、確定直前に発生した競合でも上書きしない")
func interruptedIntake() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    try FileManager.default.createDirectory(at: tmp.root, withIntermediateDirectories: true)
    let destination = tmp.root.appending(path: "new.png")
    #expect(throws: CancellationError.self) {
        try InboxCopy.publish(destination) { partial in
            try Data("half".utf8).write(to: partial)
            throw CancellationError()
        }
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.root.path).isEmpty)
    let collision = try InboxCopy.publish(destination) { partial in
        try Data("new".utf8).write(to: partial)
        try Data("other".utf8).write(to: destination)
    }
    #expect(collision == .collision)
    #expect(try Data(contentsOf: destination) == Data("other".utf8))
    #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.root.path) == ["new.png"])
}

@Test("別ライブラリの登録先とその親を、未接続の間に新しい素材で埋めない")
func reservedDestination() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try await inbox(tmp)
    var folders = try await db.folders()
    let work = try tmp.file("保管/納品/完成/test.mov")
    try folders.choose(work.deletingLastPathComponent(), for: .works)
    try await db.save(folders)
    for name in ["撮影", "納品"] {
        let reserved = tmp.root.appending(path: "保管/" + name)
        try FileManager.default.moveItem(at: reserved, to: tmp.root.appending(path: name))
        let source = try tmp.file("別/" + name + "/絵.png").deletingLastPathComponent()
        await #expect(throws: IntakeError.separateLibrary) { try await db.accept(source) }
        #expect(!FileManager.default.fileExists(atPath: reserved.path))
    }
}

@Test("排他的なコピーで同名の別ファイルを置換しない")
func exclusiveIntakeCollision() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let source = try tmp.file("source/a.png"), final = tmp.root.appending(path: "a.png")
    try InboxCopy.copyExclusive(source, to: final)
    try Data("later".utf8).write(to: source)
    #expect(throws: IntakeError.groupCollision) { try InboxCopy.copyExclusive(source, to: final) }
    #expect(try Data(contentsOf: final) == Data("original".utf8))
}

@Test("取り込み先で付属と音声を確認し、確定後の検査に失敗した場合は新しい組だけを戻す")
func intakeVolumeRollback() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let parent = ProcessInfo.processInfo.environment["SOZAI_INTAKE_TEST_ROOT"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? tmp.root
    let dir = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    let pairs = try ["voice.txt", "voice.wav"].map { name in
        let file = try tmp.file("input/" + name)
        return try IntakeCopyPair(source: file, final: dir.appending(path: name), existing: false, stamp: ExportStamp(file))
    }
    #expect(throws: IntakeError.changed) {
        try InboxCopy.publishGroup(pairs, beforePublish: {}, afterPublish: {
            for pair in pairs { #expect(fm.contentsEqual(atPath: pair.source.path, andPath: pair.final.path)) }
            throw IntakeError.changed
        }, copying: { try fm.copyItem(at: $0, to: $1) })
    }
    for pair in pairs {
        #expect(!fm.fileExists(atPath: pair.final.path))
        #expect(try Data(contentsOf: pair.source) == Data("original".utf8))
    }
}
