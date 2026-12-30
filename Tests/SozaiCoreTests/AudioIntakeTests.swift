import Foundation
@testable import SozaiCore
import Testing

private func audioDestination(_ tmp: TestStorage) async throws -> (Catalog, URL) {
    let first = try tmp.file("library/existing.png")
    let root = first.deletingLastPathComponent()
    var folders = LibraryFolders()
    try folders.choose(root, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    _ = try await db.scan(.materials)
    return (db, root)
}

@Test("外部 WAV 単独・付属同時選択・複数組をまとめ、両選択で新着は本体だけを数える")
func audioGroupIntake() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, root) = try await audioDestination(tmp)
    let a = try tmp.file("source/voice.01.WAV")
    try writeTestSound(a, frames: 160)
    let txt = try tmp.file("source/voice.01.TxT")
    let lab = try tmp.file("source/voice.01.LAB")
    try Data("synthetic text".utf8).write(to: txt)
    try Data("0 100 a".utf8).write(to: lab)
    let b = try tmp.file("source/second.wav")
    let btxt = try tmp.file("source/second.txt")
    _ = try tmp.file("source/voice.txt")
    let actual = try await db.prepareIntake([a])
    let first = try #require(actual.first?.audio)
    #expect(actual.count == 1 && first.fileCount == 3 && !first.needsReview)
    let plan = try await db.prepareIntake([txt, a, lab, a, b, btxt])
    #expect(plan.count == 2)
    #expect(plan.first?.audio == first)
    #expect(plan.last?.audio?.fileCount == 2)
    #expect(try await db.accept(plan[0], includeCompanions: true) == .copied)
    #expect(try await db.accept(plan[1], includeCompanions: false) == .copied)
    for file in [a, txt, lab, b] {
        let copied = root.appending(path: file.lastPathComponent)
        #expect(try Data(contentsOf: copied) == Data(contentsOf: file))
    }
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: btxt.lastPathComponent).path))
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "voice.txt").path))
    let scan = try await db.scan(.materials)
    #expect(scan.items.count == 3)
    #expect(Set(scan.items.filter(InboxFilter.latest.matches).map(\.file.lastPathComponent)) == [a.lastPathComponent, b.lastPathComponent])
    #expect(Set(scan.items.filter(InboxFilter.pending.matches).map(\.file.lastPathComponent)) == [a.lastPathComponent, b.lastPathComponent])
    let copied = try #require(scan.items.first { $0.file.lastPathComponent == a.lastPathComponent })
    #expect(Set(copied.companions.compactMap { $0.file?.lastPathComponent }) == [txt.lastPathComponent, lab.lastPathComponent])
    #expect(try await db.accept(plan[0], includeCompanions: true) == .existing)
    let same = try await db.scan(.materials)
    #expect(same.items == scan.items)
}

@Test("付属だけの衝突・別の組への結合・選択後の変更は事前に拒否し、既存の原本も触らない")
func audioGroupCollisions() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, root) = try await audioDestination(tmp)
    let wav = try tmp.file("source/voice.wav")
    let txt = try tmp.file("source/voice.txt")
    _ = try tmp.file("source/voice.lab")
    try Data("wanted".utf8).write(to: txt)
    let conflict = try tmp.file("library/voice.txt")
    try Data("existing".utf8).write(to: conflict)
    let plan = try #require(try await db.prepareIntake([wav]).first)
    #expect(try await db.accept(plan, includeCompanions: true) == .collision)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "voice.wav").path))
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "voice.lab").path))
    #expect(try Data(contentsOf: conflict) == Data("existing".utf8))
    #expect(try await db.accept(plan, includeCompanions: false) == .collision)
    try Data("wanted".utf8).write(to: conflict)
    let oldStamp = try ExportStamp(URL(fileURLWithPath: try #require(conflict.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)))
    #expect(try await db.accept(plan, includeCompanions: true) == .copied)
    #expect(try ExportStamp(oldStamp.url) == oldStamp)
    let imported = try #require(try await db.scan(.materials).items.first { $0.file.lastPathComponent == "voice.wav" })
    _ = try await db.setCompanion(id: imported.id, role: .txt, choice: .excluded)
    #expect(try await db.accept(plan, includeCompanions: true) == .collision)
    #expect(try await db.accept(plan, includeCompanions: false) == .existing)
    let changed = try tmp.file("source/changed.wav")
    let select = try #require(try await db.prepareIntake([changed]).first)
    _ = try tmp.file("source/changed.txt")
    await #expect(throws: IntakeError.changed) {
        try await db.accept(select, includeCompanions: true)
    }
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "changed.wav").path))
    let plain = try tmp.file("source/plain.wav")
    _ = try tmp.file("library/plain.lab")
    #expect(try await db.accept(plain) == .collision)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "plain.wav").path))
    #expect(try Data(contentsOf: wav) == Data("original".utf8))
    #expect(try Data(contentsOf: txt) == Data("wanted".utf8))
}

@Test("管理内の音声とフォルダ単位のコピーを変えず、別ライブラリと付属単独を拒否する")
func audioIntakeBoundaries() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, root) = try await audioDestination(tmp)
    let wav = try tmp.file("library/local.wav")
    let txt = try tmp.file("library/local.txt")
    let managed = try await db.prepareIntake([txt, wav])
    #expect(managed.count == 1 && managed.first?.audio == nil)
    #expect(try await db.accept(try #require(managed.first), includeCompanions: true) == .existing)
    let directory = try tmp.file("source/set/deep/voice.wav").deletingLastPathComponent().deletingLastPathComponent()
    _ = try tmp.file("source/set/deep/voice.txt")
    _ = try tmp.file("source/set/README.txt")
    let group = try #require(try await db.prepareIntake([directory]).first)
    #expect(group.audio == nil)
    #expect(try await db.accept(group, includeCompanions: false) == .copied)
    #expect(try Data(contentsOf: root.appending(path: "set/README.txt")) == Data("original".utf8))
    #expect(try Data(contentsOf: root.appending(path: "set/deep/voice.txt")) == Data("original".utf8))
    let foreign = try tmp.file("record/foreign.wav")
    _ = try tmp.file("record/foreign.txt")
    var scope = try await db.folders()
    try scope.choose(foreign.deletingLastPathComponent(), for: .footage)
    try await db.save(scope)
    let blocked = try #require(try await db.prepareIntake([foreign]).first)
    await #expect(throws: IntakeError.separateLibrary) { try await db.accept(blocked, includeCompanions: true) }
    let only = try #require(try await db.prepareIntake([txt]).first)
    await #expect(throws: IntakeError.unsupported) { try await db.accept(only, includeCompanions: true) }
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "foreign.wav").path))
    let scan = try await db.scan(.materials)
    #expect(Set(scan.items.map(\.file.lastPathComponent)) == ["existing.png", "local.wav", "voice.wav"])
}

@Test("同一組の途中の書込み失敗、中止、確定直前の衝突は不完全な組を残さず、他者が置いたファイルを維持")
func stagedAudioGroup() throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let sourceA = try tmp.file("source/voice.txt")
    let sourceB = try tmp.file("source/voice.wav")
    let dest = tmp.root.appending(path: "dest")
    try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
    let side = dest.appending(path: "voice.txt"), body = dest.appending(path: "voice.wav")
    let pairs = [
        IntakeCopyPair(source: sourceA, final: side, existing: false, stamp: try ExportStamp(sourceA)),
        IntakeCopyPair(source: sourceB, final: body, existing: false, stamp: try ExportStamp(sourceB))
    ]
    let fm = FileManager.default
    func copy(_ source: URL, _ partial: URL) throws { try fm.copyItem(at: source, to: partial) }
    #expect(throws: POSIXError(.ENOSPC)) {
        try InboxCopy.publishGroup(pairs, beforePublish: {}, afterPublish: {}, copying: { source, partial in
            if source == sourceB { throw POSIXError(.ENOSPC) }
            try copy(source, partial)
        })
    }
    #expect(try fm.contentsOfDirectory(atPath: dest.path).isEmpty)
    #expect(throws: CancellationError.self) {
        try InboxCopy.publishGroup(pairs, beforePublish: { throw CancellationError() },
                                   afterPublish: {}, copying: copy)
    }
    #expect(try fm.contentsOfDirectory(atPath: dest.path).isEmpty)
    #expect(throws: IntakeError.groupCollision) {
        try InboxCopy.publishGroup(pairs, beforePublish: { try Data("other".utf8).write(to: body) },
                                   afterPublish: {}, copying: copy)
    }
    #expect(try fm.contentsOfDirectory(atPath: dest.path) == ["voice.wav"])
    #expect(try Data(contentsOf: body) == Data("other".utf8))
    try fm.removeItem(at: body)
    #expect(throws: CancellationError.self) {
        try InboxCopy.publishGroup(pairs, beforePublish: {}, afterPublish: { throw CancellationError() }, copying: copy)
    }
    #expect(try fm.contentsOfDirectory(atPath: dest.path).isEmpty)
    #expect(throws: IntakeError.rollbackIncomplete) {
        try InboxCopy.publishGroup(pairs, beforePublish: {}, afterPublish: {
            try Data("other".utf8).write(to: side, options: .atomic)
            throw CancellationError()
        }, copying: copy)
    }
    #expect(try fm.contentsOfDirectory(atPath: dest.path) == ["voice.txt"])
    #expect(try Data(contentsOf: side) == Data("other".utf8))
    #expect(try Data(contentsOf: sourceA) == Data("original".utf8))
    #expect(try Data(contentsOf: sourceB) == Data("original".utf8))
}

@Test("大小文字区別の別候補や共有 WAV は曖昧として一括コピーせず、音声だけなら選択できる")
func ambiguousAudioIntake() async throws {
    let tmp = TestStorage()
    let location = ProcessInfo.processInfo.environment["SOZAI_CASE_SENSITIVE_TEST_ROOT"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? tmp.root
    let dir = location.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir); try? tmp.remove() }
    let source = dir.appending(path: "source", directoryHint: .isDirectory)
    let root = dir.appending(path: "destination", directoryHint: .isDirectory)
    try fm.createDirectory(at: source, withIntermediateDirectories: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let body = source.appending(path: "voice.wav"), txt = source.appending(path: "voice.txt")
    let duplicate = source.appending(path: "voice.TXT"), competing = source.appending(path: "voice.WAV")
    try Data("wave".utf8).write(to: body)
    try Data("text".utf8).write(to: txt)
    if fm.fileExists(atPath: duplicate.path) {
        try #require(ProcessInfo.processInfo.environment["SOZAI_CASE_SENSITIVE_TEST_ROOT"] == nil)
        return
    }
    var scope = LibraryFolders()
    try scope.choose(root, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    try Data("other text".utf8).write(to: duplicate)
    let ambiguous = try #require(try await db.prepareIntake([body, txt, duplicate]).first)
    #expect(try await db.prepareIntake([body, txt, duplicate]).count == 1)
    #expect(ambiguous.audio?.needsReview == true)
    #expect(ambiguous.audio?.candidates.count == 2)
    await #expect(throws: IntakeError.ambiguousCompanions) {
        try await db.accept(ambiguous, includeCompanions: true)
    }
    #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    try fm.removeItem(at: duplicate)
    try Data("another WAV".utf8).write(to: competing)
    let shared = try #require(try await db.prepareIntake([body]).first)
    #expect(shared.audio?.needsReview == true)
    await #expect(throws: IntakeError.ambiguousCompanions) {
        try await db.accept(shared, includeCompanions: true)
    }
    #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
    #expect(try await db.accept(shared, includeCompanions: false) == .copied)
    #expect(try fm.contentsOfDirectory(atPath: root.path) == ["voice.wav"])
    try fm.removeItem(at: competing)
    let unambiguous = try #require(try await db.prepareIntake([body]).first)
    #expect(unambiguous.audio?.needsReview == false)
    try Data("other body".utf8).write(to: root.appending(path: "voice.WAV"))
    #expect(try await db.accept(unambiguous, includeCompanions: true) == .collision)
    #expect(!fm.fileExists(atPath: root.appending(path: "voice.txt").path))
    #expect(try Data(contentsOf: root.appending(path: "voice.WAV")) == Data("other body".utf8))
    #expect(try Data(contentsOf: txt) == Data("text".utf8))
}

@Test("大小文字別名で一致する本体や非表示の同名付属を架空の確定候補にしない")
func audioDestinationSpelling() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, root) = try await audioDestination(tmp)
    let body = try tmp.file("source/Voice.WAV")
    let txt = try tmp.file("source/Voice.txt")
    let existing = try tmp.file("library/voice.wav")
    if FileManager.default.fileExists(atPath: root.appending(path: body.lastPathComponent).path) {
        let item = try #require(try await db.prepareIntake([body]).first)
        #expect(try await db.accept(item, includeCompanions: true) == .collision)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: txt.lastPathComponent).path))
        #expect(try Data(contentsOf: existing) == Data("original".utf8))
    }
    let hidden = try tmp.file("library/other.txt")
    var hiddenURL = hidden
    var values = URLResourceValues()
    values.isHidden = true
    try hiddenURL.setResourceValues(values)
    let other = try tmp.file("source/other.wav")
    _ = try tmp.file("source/other.txt")
    let item = try #require(try await db.prepareIntake([other]).first)
    #expect(try await db.accept(item, includeCompanions: true) == .collision)
    #expect(!FileManager.default.fileExists(atPath: root.appending(path: "other.wav").path))
    #expect(try Data(contentsOf: hidden) == Data("original".utf8))
}
