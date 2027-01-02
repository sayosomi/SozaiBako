import Foundation
@testable import SozaiCore
import Testing

private func makeFolderDestination(_ tmp: TestStorage) throws -> URL {
    let parent = ProcessInfo.processInfo.environment["SOZAI_INTAKE_TEST_ROOT"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? tmp.root
    let folder = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

@Test("フォルダをドロップし、階層・空フォルダ・説明書・元データを保って画像に自動タグを付ける")
func droppedMaterialSet() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let dest = try makeFolderDestination(tmp)
    defer { try? fm.removeItem(at: dest) }
    let readme = try tmp.file("source/春の花/README.txt")
    let source = readme.deletingLastPathComponent()
    let empty = source.appending(path: "empty")
    try fm.createDirectory(at: empty, withIntermediateDirectories: false)
    _ = try tmp.file("source/春の花/色 A/flower.svg")
    _ = try tmp.file("source/春の花/色 B/flower.png")
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(dest, for: .materials)
    let path = try #require(folders.paths[.materials])
    folders[material: path].tagFirstFolder = true
    folders[material: path].commonTags = "素材"
    try await db.save(folders)
    let rule = FilenameTagRule(pattern: "flower", tags: ["花"])
    _ = try await db.saveFilenameTagRules([rule], replacing: .empty)
    _ = try await db.scan(.materials)
    let entry = try #require(try await db.prepareIntake([source]).first)
    #expect(try await db.accept(entry, includeCompanions: false) == .copied)
    let copied = dest.appending(path: source.lastPathComponent)
    #expect(try copied.resourceValues(forKeys: [.isHiddenKey]).isHidden == false)
    #expect(try fm.contentsOfDirectory(atPath: copied.appending(path: "empty").path).isEmpty)
    for relative in ["README.txt", "色 A/flower.svg", "色 B/flower.png"] {
        #expect(try Data(contentsOf: source.appending(path: relative)) == Data("original".utf8))
        #expect(try Data(contentsOf: copied.appending(path: relative)) == Data("original".utf8))
    }
    let items = try await db.scan(.materials).items
    #expect(items.count == 2)
    #expect(items.allSatisfy { $0.tagList == ["素材", "春の花", "花"] && InboxFilter.latest.matches($0) })
    try Data("changed".utf8).write(to: readme)
    #expect(try await db.accept(source) == .collision)
    #expect(try Data(contentsOf: copied.appending(path: "README.txt")) == Data("original".utf8))
    #expect(try await db.scan(.materials).items == items)
}

@Test("非表示の作業中に取り消しても、外部で追加されたファイルや既存の同名フォルダを削除しない",
      arguments: [false, true])
func folderCopyRollback(foreignFile: Bool) throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let dest = try makeFolderDestination(tmp)
    defer { try? fm.removeItem(at: dest) }
    let original = try tmp.file("source/set/nested/sample.png")
    let source = original.deletingLastPathComponent().deletingLastPathComponent()
    let target = dest.appending(path: "set", directoryHint: .isDirectory)
    let foreign = target.appending(path: "nested/external.txt")
    do {
        _ = try InboxCopy.copyDirectoryExclusive(source, to: target) {
            #expect(try target.resourceValues(forKeys: [.isHiddenKey]).isHidden == true)
            if foreignFile { try Data("external".utf8).write(to: foreign) }
            throw CancellationError()
        }
        Issue.record("取り消したセットが確定された")
    } catch {
        if foreignFile {
            #expect(error as? IntakeError == .rollbackIncomplete)
            #expect(try InboxCopy.copyDirectoryExclusive(source, to: target) == .collision)
            #expect(try Data(contentsOf: foreign) == Data("external".utf8))
        } else {
            #expect(error is CancellationError)
            #expect(!fm.fileExists(atPath: target.path))
        }
    }
    #expect(!fm.fileExists(atPath: target.appending(path: "nested/sample.png").path))
    #expect(try Data(contentsOf: original) == Data("original".utf8))
}

@Test("フォルダ内のリンクをたどらず、コピー途中のフォルダを残さない")
func folderCopyLink() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let dest = try makeFolderDestination(tmp)
    defer { try? fm.removeItem(at: dest) }
    let file = try tmp.file("other/a.png")
    let dir = try tmp.file("input/picture.svg").deletingLastPathComponent()
    try fm.createSymbolicLink(at: dir.appending(path: "link"), withDestinationURL: file)
    let target = dest.appending(path: "set", directoryHint: .isDirectory)
    #expect(throws: IntakeError.unsupported) { try InboxCopy.copyDirectoryExclusive(dir, to: target) }
    #expect(!fm.fileExists(atPath: target.path))
    #expect(try Data(contentsOf: file) == Data("original".utf8))
}
