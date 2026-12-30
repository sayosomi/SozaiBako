import Foundation
import SQLite3
@testable import SozaiCore
import Testing

private func rule(_ pattern: String, _ tags: String, regex: Bool = false,
                  sensitive: Bool = false, enabled: Bool = true) -> FilenameTagRule {
    FilenameTagRule(enabled: enabled, pattern: pattern, regex: regex, caseSensitive: sensitive,
                    tags: TagText.input(tags)!)
}

@Test("安全な正規表現: 部分一致、Unicode、文字クラス、条件、繰返し、拒否と評価上限")
func deterministicFilenameRegex() throws {
    func matches(_ pattern: String, _ names: [String], sensitive: Bool = false) throws -> [Bool] {
        let matcher = try FilenameTagMatcher([rule(pattern, "一致", regex: true, sensitive: sensitive)])
        return try names.map { filename in
            var budget = 4_000_000
            return try !matcher.additions(filename, budget: &budget).isEmpty
        }
    }
    #expect(try matches("^(BGM|SE)_[0-9]{2,3}\\.(wav|mp3)$", ["bgm_12.WAV","SE_123.mp3","BGM_1.wav","preBGM_12.wav","SE_1234.wav"]) == [true,true,false,false,false])
    #expect(try matches("撮影(?:写真|映像)?_\\d+\\.jpg$", ["夏撮影写真_12.jpg","撮影_2.JPG","撮影_abc.jpg"]) == [true,true,false])
    #expect(try matches("[^a-c]+Z$", ["dddZ","aaZ","defz","z"]) == [true,false,true,false])
    #expect(try matches("^BGM", ["BGM.wav","bgm.wav"], sensitive: true) == [true,false])
    #expect(try matches("^[A-_]$", ["A","a","_","z","!"]) == [true,true,true,true,false])
    #expect(try matches("^\\d$", ["1","１","Ⅳ","½"]) == [true,true,false,false])
    #expect(try matches("a*", ["foo"]) == [true])
    #expect(try matches("(a?)*b", ["aaaa","aaaaab"]) == [false,true])
    #expect(try matches("(a+)+$", [String(repeating:"a", count:250)+"!"]) == [false])
    for invalid in ["(", "[z-a]", "a**", "a{3,2}", "a|", "a{999}", "(?=a)", "(a)\\1", "\\q", String(repeating:"a", count:257)] {
        #expect(throws: FilenameTagError.self) { try FilenameTagMatcher([rule(invalid,"x",regex:true)]) }
    }
    #expect(throws: FilenameTagError.complex) { try FilenameTagMatcher([rule("(abc{32}){32}","x",regex:true)]) }
    #expect(throws: FilenameTagError.complex) { try FilenameTagMatcher([rule("(((a{0}){32}){32}){32}","x",regex:true)]) }
    let matcher = try FilenameTagMatcher([rule("(a+)+$", "x", regex:true)])
    var budget = 10
    #expect(throws: FilenameTagError.complex) { try matcher.additions("aaaaaaaa!", budget:&budget) }
}

@Test("個別の新IDのみ自動付与、親パス・付属・DRT・作品を除外、既存追加はプレビューと原子的Undo")
func filenameTagRegistrationAndPreview() async throws {
    let tmp = TestStorage(); defer { try? tmp.remove() }
    let a = try tmp.file("BGM-materials/BGM_01.wav")
    _ = try tmp.file("BGM-materials/BGM_01.txt")
    _ = try tmp.file("BGM-materials/BGM_01.lab")
    let b = try tmp.file("BGM-materials/plain.wav")
    _ = try tmp.file("BGM-materials/BGM_01.drt")
    let photo = try tmp.file("photos/BGM_01.jpg"), video = try tmp.file("videos/BGM_01.mp4")
    _ = try tmp.file("videos/BGM_01M01.xml")
    let work = try tmp.file("works/BGM_01.mov")
    let db = try Catalog(locations:tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(a.deletingLastPathComponent(),for:.materials)
    try folders.choose(video.deletingLastPathComponent(),for:.footage)
    try folders.chooseRoot(photo.deletingLastPathComponent(),for:.photos)
    try folders.choose(work.deletingLastPathComponent(),for:.works)
    try await db.save(folders)
    let material = try await db.scan(.materials).items
    let oldA = try #require(material.first { $0.file.lastPathComponent == a.lastPathComponent })
    let oldB = try #require(material.first { $0.file.lastPathComponent == b.lastPathComponent })
    try await db.edit([oldA.id], changes:[.tags:"manual, ＢＧＭ, 旧 タグ"])
    _ = try await db.createMaterialGroup(members:[oldA.id,oldB.id],representative:oldB.id)
    let initial = try await db.filenameTagRules()
    #expect(initial == .empty)
    let rules = [
        rule("bgm", "BGM \"new tag\""),
        rule("^BGM_\\d+\\.(jpg|mp4|wav)$", "bgm 音", regex:true),
        rule("BGM", "disabled", enabled:false),
        rule("BGM", "upper", sensitive:true),
        rule("plain", "plain-tag")
    ]
    let saved = try await db.saveFilenameTagRules(rules, replacing:initial)
    #expect(try await db.tryFilenameTagRule(rules[0],filename:"/bgm/none.wav") == [])
    #expect(try await db.tryFilenameTagRule(rules[0],filename:"/other/bgm.wav") == ["BGM","new tag"])
    #expect(try await db.scan(.materials).items.first { $0.id == oldA.id }?.tagList == ["manual","ＢＧＭ","旧 タグ"])
    let cover = try tmp.file("BGM-materials/BGM-cover.png")
    var workInfo = WorkInfo(video:work); workInfo.cover = cover
    _ = try await db.saveWork(video:work,info:workInfo)
    let newFile = try tmp.file("BGM-materials/bgm_02.wav")
    let newItems = try await db.scan(.materials).items
    #expect(newItems.first { $0.file.lastPathComponent == newFile.lastPathComponent }?.tagList == ["BGM","new tag","音"])
    #expect(newItems.first { $0.file.pathExtension == "drt" }?.tags == "")
    #expect(newItems.first { $0.file.lastPathComponent == cover.lastPathComponent }?.tags == "")
    let shot = try await db.scan(.footage, analyzeFootage:false).items
    #expect(shot.count == 2 && shot.allSatisfy { $0.tagList == ["BGM","new tag","音","upper"] })
    #expect(try await db.scan(.works).items.allSatisfy { $0.tags.isEmpty })
    let plan = try await db.previewFilenameTags()
    #expect(plan.entries.map(\.id) == [oldA.id,oldB.id].sorted())
    #expect(plan.entries.first { $0.id == oldA.id }?.additions == ["new tag","音","upper"])
    #expect(plan.entries.first { $0.id == oldB.id }?.additions == ["plain-tag"])
    #expect(try await db.assets(in:.materials).first { $0.id == oldB.id }?.tags == "")
    // 別接続の手動タグ更新では全件不成立。
    let other = try Catalog(locations:tmp.locations)
    try await other.edit([oldB.id], changes:[.tags:"manual2"])
    await #expect(throws: FilenameTagError.stale) { try await db.applyFilenameTags(plan) }
    #expect(try await db.assets(in:.materials).first { $0.id == oldA.id }?.tagList == ["manual","ＢＧＭ","旧 タグ"])
    // 設定改訂にも反応。同じ内容に戻しても別の版。
    let second = try await db.previewFilenameTags()
    let edited = try await db.saveFilenameTagRules(rules, replacing:saved)
    await #expect(throws: FilenameTagError.stale) { try await db.applyFilenameTags(second) }
    let third = try await db.previewFilenameTags()
    let oldLocation = tmp.root.appending(path:"offline")
    try FileManager.default.moveItem(at:photo.deletingLastPathComponent(),to:oldLocation)
    await #expect(throws: FilenameTagError.unavailable) { try await db.applyFilenameTags(third) }
    let readyVideo = try tmp.file("videos/BGM_03.mp4")
    let partial = try await db.scan(.footage, analyzeFootage:false)
    #expect(partial.rootStates == [.footage:.ready,.photos:.unavailable])
    #expect(partial.items.first { $0.file.lastPathComponent == readyVideo.lastPathComponent }?.tagList == ["BGM","new tag","音","upper"])
    try FileManager.default.moveItem(at:oldLocation,to:photo.deletingLastPathComponent())
    let fourth = try await db.previewFilenameTags()
    let moved = tmp.root.appending(path:"old.wav")
    try FileManager.default.moveItem(at:b,to:moved)
    try Data("replacement".utf8).write(to:b)
    await #expect(throws: FilenameTagError.stale) { try await db.applyFilenameTags(fourth) }
    try FileManager.default.removeItem(at:b)
    try FileManager.default.moveItem(at:moved,to:b)
    let receipt = try #require(try await db.applyFilenameTags(try await db.previewFilenameTags()))
    #expect(receipt.count == 2 && receipt.isFilenameTagEdit)
    #expect(try await db.assets(in:.materials).first { $0.id == oldA.id }?.tagList == ["manual","ＢＧＭ","旧 タグ","new tag","音","upper"])
    #expect(try await db.assets(in:.materials).first { $0.id == oldB.id }?.tagList == ["manual2","plain-tag"])
    try await db.undoEdit(receipt)
    #expect(try await db.assets(in:.materials).first { $0.id == oldA.id }?.tagList == ["manual","ＢＧＭ","旧 タグ"])
    #expect(try await db.assets(in:.materials).first { $0.id == oldB.id }?.tagList == ["manual2"])
    _ = try await db.saveFilenameTagRules([], replacing:edited)
    #expect(try await db.scan(.materials).items.first { $0.file.lastPathComponent == newFile.lastPathComponent }?.tagList == ["BGM","new tag","音"])
    #expect(try await db.previewFilenameTags().entries.isEmpty)
    #expect(try Data(contentsOf:a) == Data("original".utf8))
}

@Test("ルール設定の競合・不正入力・旧v10バックアップ移行・新規バックアップ復元")
func filenameTagRuleBackup() async throws {
    let tmp = TestStorage(), restoration = TestStorage(), oldRestoration = TestStorage()
    let domain = "test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName:domain))
    defer { try? tmp.remove(); try? restoration.remove(); try? oldRestoration.remove(); defaults.removePersistentDomain(forName:domain) }
    let db = try Catalog(locations:tmp.locations)
    let file = try tmp.file("media/a.png")
    var folders = LibraryFolders(); try folders.choose(file.deletingLastPathComponent(),for:.materials); try await db.save(folders)
    let id = try #require(try await db.scan(.materials).items.first?.id)
    try await db.edit([id],changes:[.tags:"old value"])
    // 旧版エクスポートの実際のスキーマを再現した控え。新テーブルを削りv10に戻す。
    let conn = try Database(file:tmp.locations.support.appending(path:"Library.sqlite"))
    try conn.execute("DROP TABLE filename_tag_rules; PRAGMA user_version = 10")
    let oldBackup = tmp.root.appending(path:"old-backup")
    try await db.backup(to:oldBackup,preferences:PersonalSettings(defaults))
    let oldParent = oldRestoration.locations.support.deletingLastPathComponent()
    try FileManager.default.createDirectory(at:oldParent,withIntermediateDirectories:true)
    try Catalog.restore(from:oldBackup,into:oldParent)
    try Catalog.activateRestore(at:oldRestoration.locations,defaults:defaults)
    let migrated = try Catalog(locations:oldRestoration.locations)
    #expect(try await migrated.filenameTagRules() == .empty)
    #expect(try await migrated.assets(in:.materials).first?.tags == "old value")
    let initial = try await migrated.filenameTagRules()
    await #expect(throws: FilenameTagError.syntax) { try await migrated.saveFilenameTagRules([rule("(","x",regex:true)],replacing:initial) }
    await #expect(throws: FilenameTagError.invalidTags) { try await migrated.saveFilenameTagRules([FilenameTagRule(pattern:"a",tags:["BGM","bgm"])],replacing:initial) }
    let saved = try await migrated.saveFilenameTagRules([rule("a","new")],replacing:initial)
    await #expect(throws: FilenameTagError.stale) { try await migrated.saveFilenameTagRules([],replacing:initial) }
    let backup = tmp.root.appending(path:"new-backup")
    try await migrated.backup(to:backup,preferences:PersonalSettings(defaults))
    let parent = restoration.locations.support.deletingLastPathComponent()
    try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
    try Catalog.restore(from:backup,into:parent)
    try Catalog.activateRestore(at:restoration.locations,defaults:defaults)
    let restored = try Catalog(locations:restoration.locations)
    #expect(try await restored.filenameTagRules() == saved)
    #expect(try await restored.assets(in:.materials).first?.tags == "old value")
    #expect(try await restored.previewFilenameTags().entries.first?.additions == ["new"])
}

@Test("評価量上限に達した走査・既存プレビューは部分適用しない")
func filenameTagBudgetAtomic() async throws {
    let tmp = TestStorage(); defer { try? tmp.remove() }
    let first = try tmp.file("source/first.png")
    var folders = LibraryFolders(); try folders.choose(first.deletingLastPathComponent(),for:.materials)
    let db = try Catalog(locations:tmp.locations); try await db.save(folders)
    _ = try await db.scan(.materials)
    let rules = [rule(".","applied")] + (0..<31).map { _ in
        rule(String(repeating:"z",count:256),"never")
    }
    let settings = try await db.saveFilenameTagRules(rules,replacing:.empty)
    var originals = [URL]()
    for i in 0..<20 { originals.append(try tmp.file("source/"+String(repeating:"a",count:220)+"-\(i).png")) }
    await #expect(throws: FilenameTagError.complex) { try await db.scan(.materials) }
    #expect(try await db.assets(in:.materials).map(\.tags) == [""])
    #expect(originals.allSatisfy { FileManager.default.fileExists(atPath:$0.path) })
    let cleared = try await db.saveFilenameTagRules([],replacing:settings)
    #expect(try await db.scan(.materials).items.count == 21)
    _ = try await db.saveFilenameTagRules(rules,replacing:cleared)
    await #expect(throws: FilenameTagError.complex) { try await db.previewFilenameTags() }
    #expect(try await db.assets(in:.materials).allSatisfy { $0.tags.isEmpty })
    // 両方の物理ルートが単独では上限内でも、同じ撮影画面の登録処理全体では超過する。
    let video = try tmp.file("movies/first.mp4")
    let photo = try tmp.file("photos/first.png")
    for i in 0..<8 {
        _ = try tmp.file("photos/"+String(repeating:"a",count:220)+"-\(i).png")
        _ = try tmp.file("movies/"+String(repeating:"a",count:220)+"-\(i).mp4")
    }
    try folders.choose(video.deletingLastPathComponent(),for:.footage)
    try folders.chooseRoot(photo.deletingLastPathComponent(),for:.photos)
    try await db.save(folders)
    await #expect(throws: FilenameTagError.complex) { try await db.scan(.footage,analyzeFootage:false) }
    #expect(try await db.assets(in:.footage).isEmpty)
    #expect(FileManager.default.fileExists(atPath:video.path))
    // 個々のルートの量は許容範囲であり、失敗は連続した処理全体の予算による。
    try folders.chooseRoot(photo.deletingLastPathComponent(),for:.photos)
    let photoPath = folders.photoPath
    folders.photoPath = nil; try await db.save(folders)
    let videos = try await db.scan(.footage,analyzeFootage:false)
    #expect(videos.items.count == 9 && videos.items.allSatisfy { $0.tagList == ["applied"] })
    folders.paths[.footage] = nil; folders.photoPath = photoPath; try await db.save(folders)
    let photos = try await db.scan(.footage,analyzeFootage:false)
    #expect(photos.items.count == 9 && photos.items.allSatisfy { $0.tagList == ["applied"] })
}


@Test("実DRTの全クリップで登録評価量を共有し、超過時は履歴と新規IDを一括取消・簡易ルールで再試行")
func filenameTagDRTOperationBudget() async throws {
    let tmp = TestStorage(); defer { try? tmp.remove() }
    let workRoot = try tmp.file("works/fixture.txt").deletingLastPathComponent()
    let movie = workRoot.appending(path:"finished.mov"), drt = workRoot.appending(path:"finished.drt")
    try await makeMovie(movie,vertical:false,frames:20)
    let db = try Catalog(locations:tmp.locations)
    var files = [URL]()
    for i in 0..<20 {
        files.append(try tmp.file("materials/" + String(repeating:"a",count:220) + "-\(i).png"))
    }
    var folders = LibraryFolders()
    try folders.choose(files[0].deletingLastPathComponent(),for:.materials)
    try folders.choose(workRoot,for:.works)
    try await db.save(folders)
    let work = try await db.saveWork(video:movie,info:WorkInfo(video:movie))
    let clips = try files.enumerated().map { index, file in clipFixture(try actualPath(file),index,1) }.joined()
    try archiveFixture(drt,xml:sequenceFixture(trackFixture(clips)))
    let detected = try await db.detectExports {}
    #expect(detected.changed == [work])
    let before = try #require(try await db.versionList().first)
    let rules = [rule(".png","tag")] + (0..<31).map { _ in
        rule(String(repeating:"z",count:256),"never")
    }
    let settings = try await db.saveFilenameTagRules(rules,replacing:.empty)
    // 同じファイル集合の通常走査と実DRTの直接照合は同じ上限。旧版は後者だけ予算を毎クリップ初期化していた。
    await #expect(throws: FilenameTagError.complex) { try await db.scan(.materials) }
    await #expect(throws: FilenameTagError.complex) { try await db.refreshUsage() }
    #expect(try await db.assets(in:.materials).isEmpty)
    #expect(try await db.versionList().first?.history == before.history)
    _ = try await db.saveFilenameTagRules([rule(".png","tag")],replacing:settings)
    try await db.refreshUsage()
    let after = try await db.assets(in:.materials)
    #expect(after.count == 20 && after.allSatisfy { $0.tagList == ["tag"] })
    let report = try #require(try await db.versionList().first?.history)
    #expect(report.used.count == 20 && report.pending.isEmpty && report.warning == nil)
    #expect(Set(report.used.compactMap(\.asset)) == Set(after.map(\.id)))
    #expect(report.recorded != nil)
}
