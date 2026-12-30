import CryptoKit
import Foundation
import SQLite3
@testable import SozaiCore
import Testing

private func relation(_ asset: Asset, _ role: CompanionRole) throws -> CompanionRelation {
    try #require(asset.companions.first { $0.role == role })
}

@Test("同じ階層・最後の拡張子・大小文字と対象外を区別し、付属だけを登録しない")
func companionInventory() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let wav = try tmp.file("assets/a/voice.01.WAV")
    try writeTestSound(wav, frames: 160)
    let txt = try tmp.file("assets/a/voice.01.TxT")
    let lab = try tmp.file("assets/a/voice.01.LAB")
    let other = try tmp.file("assets/b/voice.01.wav")
    _ = try tmp.file("assets/b/voice.01-old.txt")
    _ = try tmp.file("assets/a/voice.txt")
    _ = try tmp.file("assets/b/VOICE.01.txt") // case-sensitive stem comparison (APFS may ignore case on disk)
    _ = try tmp.file("assets/a/voice.01.extra.txt")
    _ = try tmp.file("assets/a/.hidden.wav")
    _ = try tmp.file("assets/a/.hidden.txt")
    _ = try tmp.file("assets/other/voice.01.lab")
    _ = try tmp.file("assets/footage/voice.01.txt")
    _ = try tmp.file("assets/container.app/Contents/inside.wav")
    _ = try tmp.file("assets/container.app/Contents/inside.txt")
    try FileManager.default.createSymbolicLink(at: other.deletingPathExtension().appendingPathExtension("lab"),
                                               withDestinationURL: lab)
    let folder = tmp.root.appending(path: "assets")
    var scope = LibraryFolders()
    try scope.choose(folder, for: .materials)
    try scope.choose(folder.appending(path: "footage"), for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let scan = try await db.scan(.materials)
    #expect(scan.state == .ready)
    #expect(scan.items.count == 2)
    let one = try #require(scan.items.first { $0.file.lastPathComponent == wav.lastPathComponent })
    let two = try #require(scan.items.first { $0.file.lastPathComponent == other.lastPathComponent })
    #expect(try relation(one, .txt).file?.lastPathComponent == txt.lastPathComponent)
    #expect(try relation(one, .lab).file?.lastPathComponent == lab.lastPathComponent)
    #expect(try relation(two, .txt).file == nil)
    #expect(try relation(two, .lab).file == nil)
    #expect(try await db.assets(in: .materials).count == 2)
}

@Test("走査順とは独立し、同役割複数・共有候補は決め打ちせず、確定と解除を分離する")
func companionAmbiguity() throws {
    func url(_ name: String) -> URL { URL(fileURLWithPath: "/synthetic/" + name, isDirectory: false) }
    let a = url("voice.wav"), b = url("voice.WAV")
    let x = url("voice.txt"), y = url("voice.TXT"), lab = url("voice.lab"), stray = url("VOICE.lab")
    let bodies: [Int64: URL] = [1: a, 2: b]
    let files = [x, y, lab, stray]
    let result = CompanionPolicy.audio.resolve(bodies: bodies, files: files, choices: [:])
    #expect(result == CompanionPolicy.audio.resolve(bodies: bodies, files: files.reversed(), choices: [:]))
    for list in result.values {
        #expect(list.allSatisfy { $0.needsReview && $0.file == nil })
        #expect(list.first { $0.role == .txt }?.candidates.count == 2)
    }
    let picked = CompanionPolicy.audio.resolve(bodies: bodies, files: files, choices: [
        1: [.txt: .selected(x), .lab: .excluded],
        2: [.txt: .selected(y)]
    ])
    #expect(picked[1]?.first { $0.role == .txt }?.file == x)
    #expect(picked[2]?.first { $0.role == .txt }?.file == y)
    #expect(picked[2]?.first { $0.role == .lab }?.file == lab)
    let collision = CompanionPolicy.audio.resolve(bodies: bodies, files: files, choices: [
        1: [.txt: .selected(x)], 2: [.txt: .selected(x)]
    ])
    #expect(collision.values.allSatisfy { $0.first { $0.role == .txt }?.file == nil })
}

@Test("追加・差し替え・消失・関連解除・再設定・切断でも音声の台帳と履歴を維持する")
func companionLifecycle() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = tmp.root.appending(path: "assets")
    _ = try tmp.file("assets/initial.png")
    var scope = LibraryFolders()
    try scope.choose(root, for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    _ = try await db.scan(.materials)
    let wav = try tmp.file("assets/voice.wav")
    try writeTestSound(wav, frames: 160)
    let first = try await db.scan(.materials)
    let asset = try #require(first.items.first { $0.file.lastPathComponent == "voice.wav" })
    #expect(asset.arrival?.latest == true && asset.arrival?.pending == true)
    try await db.edit([asset.id], changes: [.tags: "sample", .source: "https://example.invalid/sample"])
    _ = try await db.toggleFavorite(id: asset.id)
    try await db.saveLicense(documented(), for: .asset(asset.id), confirming: true)
    let video = try tmp.file("work.mov")
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    try await db.editUsage(work, action: .use(asset.id))
    let txt = try tmp.file("assets/voice.txt")
    let afterText = try await db.scan(.materials)
    let one = try #require(afterText.items.first { $0.id == asset.id })
    #expect(try relation(one, .txt).file != nil)
    #expect(try relation(one, .lab).file == nil)
    let lab = try tmp.file("assets/voice.lab")
    let afterBoth = try await db.scan(.materials)
    let both = try #require(afterBoth.items.first { $0.id == asset.id })
    #expect(try relation(both, .lab).file != nil)
    #expect(both.favorite && both.tags == "sample" && both.source == "https://example.invalid/sample")
    #expect(both.appearances.map(\.work) == [work])
    #expect(both.reviewState != .unknown)
    #expect(afterBoth.items.filter(InboxFilter.latest.matches).map(\.id) == [asset.id])
    #expect(afterBoth.items.filter(InboxFilter.pending.matches).map(\.id) == [asset.id])
    _ = try await db.setCompanion(id: asset.id, role: .txt, choice: .excluded)
    let reopened = try Catalog(locations: tmp.locations)
    let excluded = try #require(try await reopened.scan(.materials).items.first { $0.id == asset.id })
    #expect(try relation(excluded, .txt).file == nil)
    #expect(try relation(excluded, .txt).choice == .excluded)
    #expect(try relation(excluded, .lab).file != nil)
    #expect(try Data(contentsOf: txt) == Data("original".utf8))
    let candidate = try #require(try relation(excluded, .txt).candidates.first)
    _ = try await reopened.setCompanion(id: asset.id, role: .txt, choice: .selected(candidate))
    try Data("replaced".utf8).write(to: txt, options: .atomic)
    let replaced = try #require(try await reopened.scan(.materials).items.first { $0.id == asset.id })
    #expect(try relation(replaced, .txt).file == candidate)
    try FileManager.default.removeItem(at: txt)
    let selectedMissing = try #require(try await reopened.scan(.materials).items.first { $0.id == asset.id })
    #expect(try relation(selectedMissing, .txt).file == nil)
    #expect(try relation(selectedMissing, .txt).needsReview)
    #expect(try relation(selectedMissing, .txt).choice == .selected(candidate))
    await #expect(throws: CompanionError.invalidSelection) {
        try await reopened.setCompanion(id: asset.id, role: .txt, choice: .selected(candidate))
    }
    _ = try tmp.file("assets/voice.txt")
    try FileManager.default.removeItem(at: lab)
    let missing = try #require(try await reopened.scan(.materials).items.first { $0.id == asset.id })
    #expect(try relation(missing, .lab).file == nil)
    let away = tmp.root.appending(path: "away")
    try FileManager.default.moveItem(at: root, to: away)
    let offline = try await reopened.scan(.materials)
    #expect(offline.state == .unavailable)
    #expect(offline.items.first { $0.id == asset.id }?.companions == missing.companions)
    let obstacle = try tmp.file("assets")
    let unreadable = try await reopened.scan(.materials)
    #expect(unreadable.state == .unreadable)
    #expect(unreadable.items.first { $0.id == asset.id }?.companions == missing.companions)
    await #expect(throws: CompanionError.unavailable) {
        try await reopened.setCompanion(id: asset.id, role: .txt, choice: .excluded)
    }
    try FileManager.default.removeItem(at: obstacle)
    try FileManager.default.moveItem(at: away, to: root)
    _ = try tmp.file("assets/voice.lab")
    let restored = try #require(try await reopened.scan(.materials).items.first { $0.id == asset.id })
    #expect(try relation(restored, .txt).file == candidate)
    #expect(try relation(restored, .lab).file != nil)
    #expect(restored.appearances.map(\.work) == [work])
}

@Test("旧形式 3 の台帳を移行し、バックアップ復元で関連解除を保つ")
func companionBackup() async throws {
    let a = TestStorage(), b = TestStorage()
    let fm = FileManager.default
    let domain = "test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer {
        try? a.remove(); try? b.remove()
        defaults.removePersistentDomain(forName: domain)
    }
    let wav = try a.file("assets/voice.wav")
    _ = try a.file("assets/voice.txt")
    var scope = LibraryFolders()
    try scope.choose(wav.deletingLastPathComponent(), for: .materials)
    let id: Int64
    do {
        let old = try Catalog(locations: a.locations)
        try await old.save(scope)
        id = try await old.register(wav, in: .materials)
        try await old.update(id: id, source: "", note: "keep")
    }
    do {
        let database = try Database(file: a.locations.support.appending(path: "Library.sqlite"))
        try database.execute("DROP TABLE companions; PRAGMA user_version=3;")
    }
    let new = try Catalog(locations: a.locations)
    let scanned = try #require(try await new.scan(.materials).items.first)
    #expect(scanned.id == id && scanned.note == "keep")
    _ = try await new.setCompanion(id: id, role: .txt, choice: .excluded)
    let backup = a.root.appending(path: "backup")
    try await new.backup(to: backup, preferences: PersonalSettings(defaults))
    let parent = b.locations.support.deletingLastPathComponent()
    try fm.createDirectory(at: parent, withIntermediateDirectories: true)
    try Catalog.restore(from: backup, into: parent)
    try Catalog.activateRestore(at: b.locations, defaults: defaults)
    let restored = try Catalog(locations: b.locations)
    let item = try #require(try await restored.scan(.materials).items.first)
    #expect(item.id == id && item.note == "keep")
    #expect(try relation(item, .txt).choice == .excluded)
    #expect(try relation(item, .txt).file == nil)
}

@Test("旧形式 3 のバックアップも検証して復元でき、起動時に移行する")
func formerCompanionBackup() async throws {
    let a = TestStorage(), b = TestStorage()
    let domain = "test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: domain))
    defer {
        try? a.remove(); try? b.remove()
        defaults.removePersistentDomain(forName: domain)
    }
    let db = try Catalog(locations: a.locations)
    let wav = try a.file("assets/voice.wav")
    var scope = LibraryFolders()
    try scope.choose(wav.deletingLastPathComponent(), for: .materials)
    try await db.save(scope)
    let id = try await db.register(wav, in: .materials)
    let backup = a.root.appending(path: "backup")
    try await db.backup(to: backup, preferences: PersonalSettings(defaults))
    // Produce the previous SQLite schema and its corresponding backup manifest.
    do {
        let old = try Database(file: backup.appending(path: "Library.sqlite"))
        try old.execute("DROP TABLE companions; PRAGMA user_version=3;")
    }
    struct Manifest: Codable {
        let format: Int
        let hashes: [Data]
    }
    let hashes = try ["Library.sqlite", "Folders.json", "Settings.json"].map {
        Data(SHA256.hash(data: try Data(contentsOf: backup.appending(path: $0))))
    }
    try JSONEncoder().encode(Manifest(format: 1, hashes: hashes))
        .write(to: backup.appending(path: "Backup.json"))
    let parent = b.locations.support.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    try Catalog.restore(from: backup, into: parent)
    try Catalog.activateRestore(at: b.locations, defaults: defaults)
    let restored = try Catalog(locations: b.locations)
    _ = try a.file("assets/voice.lab")
    let item = try #require(try await restored.scan(.materials).items.first)
    #expect(item.id == id)
    #expect(try relation(item, .lab).file != nil)
    #expect(try relation(item, .txt).file == nil)
}
