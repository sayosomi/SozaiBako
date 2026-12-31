import AppKit
@testable import SozaiCore
import SQLite3
import Testing

private func postingAsset(_ db: Catalog, _ id: Int64) async throws -> Asset {
    try #require(try await db.assets(in: .materials).first { $0.id == id })
}

private func use(_ id: Int64, key: String, candidate: Bool = false, count: Int = 1) -> SourceUse {
    SourceUse(id: key, path: nil, asset: id, library: .materials, reason: candidate ? "未確定" : nil, count: count)
}

private func postingHistory(_ uses: [SourceUse], version: Int64, tmp: TestStorage) throws {
    var history = UsageHistory()
    history.automatic = uses
    history.recorded = Date()
    let json = String(decoding: try JSONEncoder().encode(history), as: UTF8.self)
    let connection = try Database(file: tmp.locations.support.appending(path: "Library.sqlite"))
    _ = try connection.query("INSERT INTO usage_reports(version,report) VALUES(?,?)", [String(version),json]) { _ in () }
}

@Test("ニコニコの版別本文は確定使用順に初出IDと同一文面を各1回、未確認の候補や他版を除く")
@MainActor
func exactPostingCopies() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let video = try tmp.file("main.mov")
    let work = try await db.saveWork(video: video, info: WorkInfo(video: video))
    let short = try await db.saveVersion(work: work, video: tmp.file("short.mov"), name: "short", drt: nil)
    let blank = try await db.saveVersion(work: work, video: tmp.file("blank.mov"), name: "blank", drt: nil)
    let a = try await db.register(tmp.file("a.png"), in: .materials)
    let b = try await db.register(tmp.file("b.png"), in: .materials)
    let c = try await db.register(tmp.file("c.wav"), in: .materials)
    let d = try await db.register(tmp.file("d.png"), in: .materials)
    let other = try await db.register(tmp.file("other.png"), in: .materials)
    var changes = [PostingChange]()
    for id in [a,b,c,d,other] {
        try await db.edit([id], changes: [.title: "素材\(id)", .note: "個別メモ\(id)", .source: "https://example.invalid/asset/\(id)"])
        let asset = try await postingAsset(db,id)
        let patch = id == a || id == b ? PostingPatch(id: " sm00000001 ", required: true, wording: "立ち絵：サンプル工房")
            : id == c ? PostingPatch(id: "nc00000002", required: false, wording: "不要な表記")
            : id == other ? PostingPatch(id: "smOther", required: true, wording: "他版") : PostingPatch(id: "", required: false)
        changes.append(PostingChange(asset: asset, patch: patch))
    }
    _ = try await db.applyInfo([], posting: changes)
    try postingHistory([use(a,key:"a",count:2),use(b,key:"b"),use(a,key:"a-repeat"),
                        use(c,key:"c"),use(d,key:"d"),use(other,key:"pending",candidate:true)], version: work, tmp: tmp)
    try postingHistory([use(other,key:"other")], version: short, tmp: tmp)
    try postingHistory([use(d,key:"blank")], version: blank, tmp: tmp)
    let check = try await checkOf(db,work,.niconico)
    #expect(check.items.allSatisfy { $0.checked == nil })
    #expect(check.candidates.count == 1)
    let copy = try await db.currentPostingCopy(check)
    #expect(copy.ids == "sm00000001 nc00000002")
    #expect(copy.credits == "立ち絵：サンプル工房")
    #expect(try await checkOf(db,short,.niconico).postingCopy.ids == "smOther")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    #expect(CreditCopy.put(copy.ids,on:board))
    #expect(board.string(forType:.string) == "sm00000001 nc00000002")
    #expect(CreditCopy.put(copy.credits,on:board))
    #expect(board.string(forType:.string) == "立ち絵：サンプル工房")
    let blankCheck = try await checkOf(db,blank,.niconico)
    let empty = try await db.currentPostingCopy(blankCheck)
    #expect(empty.ids.isEmpty && empty.credits.isEmpty)
    #expect(!CreditCopy.put(empty.ids,on:board) && board.string(forType:.string) == copy.credits)
    await #expect(throws: PostError.stale) { _ = try await db.postingEditAssets(check, ids: [other]) }
    let before = try await db.assets(in:.materials)
    let picked = try await db.postingEditAssets(check,ids:[a,b])
    #expect(picked.map(\.id) == [a,b])
    let receipt = try #require(try await db.applyInfo([], posting: picked.map { PostingChange(asset:$0,patch:.init(wording:"同じ作者の別表記")) }, publication: check))
    #expect(receipt.count == 2)
    let updated = try await checkOf(db,work,.niconico)
    #expect(updated.postingCopy.ids == copy.ids && updated.postingCopy.credits == "同じ作者の別表記")
    #expect(updated.items.map(\.source) == check.items.map(\.source))
    #expect(updated.candidates == check.candidates)
    await #expect(throws: PostError.stale) { _ = try await db.currentPostingCopy(check) }
    await #expect(throws: PostError.stale) { _ = try await db.applyInfo([], posting: [PostingChange(asset: picked[0], patch: .init(id: "stale"))], publication: check) }
    let reopened = try Catalog(locations:tmp.locations)
    let after = try await reopened.assets(in:.materials)
    for old in before {
        let current = try #require(after.first { $0.id == old.id })
        #expect(current.title == old.title && current.note == old.note && current.source == old.source && current.posting.ids == old.posting.ids)
        if old.id != a && old.id != b { #expect(current == old) }
    }
    // キャンセルはパッチを保存しない。空本文はペーストボードを消さない。
    let cancelled = PostingPatch(wording:"保存しない")
    #expect(!cancelled.isEmpty)
    #expect(try await checkOf(reopened,work,.niconico).postingCopy.credits == "同じ作者の別表記")
    #expect(!CreditCopy.put("",on:board) && board.string(forType:.string) == copy.credits)
    try await reopened.undoEdit(receipt)
    #expect(try await reopened.assets(in:.materials) == before)
    let one = try await postingAsset(reopened,b)
    _ = try await reopened.applyInfo([],posting:[PostingChange(asset:one,patch:.init(wording:"立ち絵：同じ作者の別文面"))])
    #expect(try await checkOf(reopened,work,.niconico).postingCopy.credits == "立ち絵：サンプル工房\n立ち絵：同じ作者の別文面")
}

@Test("旧個別・共通の複数IDと文面、確認済み条件・投稿案・投稿記録を非破壊で継承し項目単位で明示変更")
func legacyPostingMigration() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations:tmp.locations)
    let a = try await db.register(tmp.file("a.png"),in:.materials)
    let b = try await db.register(tmp.file("b.png"),in:.materials)
    let c = try await db.register(tmp.file("c.png"),in:.materials)
    let video = try tmp.file("work.mov")
    let work = try await db.saveWork(video:video,info:WorkInfo(video:video))
    var first = licenseFixture(); first.workID = " sm1 "; first.wording = "共通文面"
    var second = first; second.workID = "nc2"; second.wording = "別の文面"
    var personal = first; personal.workID = "sm3"; personal.wording = "個別文面"
    try await db.saveLicense(documented([first,second]),for:.group("legacy"),confirming:true,newMembers:[a,b,c])
    try await db.saveLicense(documented([personal,second]),for:.asset(c),confirming:true)
    try postingHistory([use(a,key:"a"),use(b,key:"b"),use(c,key:"c")],version:work,tmp:tmp)
    let initial = try await checkOf(db,work,.niconico)
    try await db.review(initial,item:#require(initial.items.first),checked:true)
    let checked = try await checkOf(db,work,.niconico)
    let draft = CreditDraft(text:"以前の案",generated:"以前の生成")
    try await db.saveDraft(draft,version:work,platform:.niconico)
    let post = try await db.savePost(checked,date:"2026-04-01",url:"https://example.invalid/watch",credits:"過去の実表記")
    // 旧v8の表の構成に戻し、保存済み投稿の新しい optional 項目を持たない本物の旧JSONを作る。
    let connection = try Database(file:tmp.locations.support.appending(path:"Library.sqlite"))
    try connection.execute("DROP TABLE posting_metadata; PRAGMA user_version=8;")
    let oldPosts = try connection.query("SELECT info FROM posts") { String(cString:sqlite3_column_text($0,0)) }
    let oldJSON = try #require(oldPosts.first)
    var encoded = try #require(JSONSerialization.jsonObject(with:Data(oldJSON.utf8)) as? [String:Any])
    var rawCheck = try #require(encoded["check"] as? [String:Any])
    var rawItems = try #require(rawCheck["items"] as? [[String:Any]])
    for index in rawItems.indices { rawItems[index].removeValue(forKey:"posting") }
    rawCheck["items"] = rawItems; encoded["check"] = rawCheck
    let oldValue = String(decoding:try JSONSerialization.data(withJSONObject:encoded),as:UTF8.self)
    _ = try connection.query("UPDATE posts SET info=?",[oldValue]) { _ in () }
    let legacy = try Catalog(locations:tmp.locations)
    #expect(try connection.query("PRAGMA user_version"){sqlite3_column_int($0,0)} == [12])
    let migrated = try await checkOf(legacy,work,.niconico)
    #expect(migrated.postingCopy.ids == "sm1 nc2 sm3")
    #expect(migrated.postingCopy.credits == "共通文面\n別の文面\n個別文面")
    #expect(migrated.items.first?.checked == checked.items.first?.checked)
    let originalBook = try await legacy.licenses()
    let rawBefore = try await legacy.posts(version:work,platform:.niconico)
    #expect(rawBefore.first?.credits == post.credits && rawBefore.first?.check.items.first?.posting == nil)
    let selected = try await legacy.postingEditAssets(migrated,ids:[a])
    let aBefore = try #require(selected.first)
    #expect(aBefore.posting.ids == ["sm1","nc2"])
    _ = try await legacy.applyInfo(InfoAssist.changes(selected,fields:[.note:"メモだけ"],filling:false),
                                   posting:[PostingChange(asset:aBefore,patch:.init(wording:"新しい表記"))])
    let afterWording = try await postingAsset(legacy,a)
    #expect(afterWording.posting.ids == ["sm1","nc2"] && afterWording.posting.wordings == ["新しい表記"])
    let cBefore = try await postingAsset(legacy,c)
    _ = try await legacy.applyInfo([],posting:[PostingChange(asset:cBefore,patch:.init(id:""))])
    let cAfter = try await postingAsset(legacy,c)
    #expect(cAfter.posting.ids.isEmpty && cAfter.posting.wordings == ["個別文面","別の文面"])
    _ = try await legacy.applyInfo([],posting:[PostingChange(asset:afterWording,patch:.init(id:"nc9"))])
    let current = try await checkOf(legacy,work,.niconico)
    #expect(current.postingCopy.ids == "nc9 sm1 nc2")
    #expect(current.postingCopy.credits == "新しい表記\n共通文面\n別の文面\n個別文面")
    #expect(try await legacy.licenses().record(.asset(c)) == originalBook.record(.asset(c)))
    #expect(try await legacy.licenses().record(.group("legacy")) == originalBook.record(.group("legacy")))
    #expect(try await legacy.licenses().memberships == originalBook.memberships)
    #expect(current.items.first?.checked == checked.items.first?.checked)
    #expect(try await legacy.creditDraft(version:work,platform:.niconico) == draft)
    #expect(try await legacy.posts(version:work,platform:.niconico) == rawBefore)
    // 不正ID・古い変更対象は素材情報を含めトランザクション全体を取り消す。
    let fresh = try await postingAsset(legacy,a)
    await #expect(throws: PostingError.id) {
        _ = try await legacy.applyInfo(InfoAssist.changes([fresh],fields:[.note:"保存不可"],filling:false),
                                      posting:[PostingChange(asset:fresh,patch:.init(id:"sm1 nc2"))])
    }
    #expect(try await postingAsset(legacy,a) == fresh)
    await #expect(throws: CatalogError.unknownRecord) {
        _ = try await legacy.applyInfo([],posting:[PostingChange(asset:aBefore,patch:.init(id:"stale"))])
    }
}

@Test("編集画面の混在・既存複数値と空欄の違いを保ち明示した項目のみ変更する")
func postingDraftMixedValues() {
    let legacy = PostingInfo(ids: ["sm1", "nc2"], required: true, wordings: ["共通", "別"])
    let other = PostingInfo(ids: ["sm3"], required: false, wordings: [])
    var draft = PostingDraft(items: [legacy, other])
    #expect(draft.idMixed && draft.wordingMixed && draft.commonRequired == nil)
    #expect(draft.idText.isEmpty && draft.wordingText.isEmpty && draft.showWording && draft.patch.isEmpty)
    draft.patch.wording = "一括した表記"
    #expect(draft.patch.id == nil && draft.patch.required == nil && draft.wordingText == "一括した表記")
    #expect(draft.patch.applying(to: legacy).ids == legacy.ids)
    #expect(!draft.patch.applying(to: other).required)
    draft.patch.required = false
    #expect(!draft.showWording)
    draft.patch.id = ""
    #expect(draft.patch.applying(to: legacy).ids.isEmpty)
    let single = PostingDraft(items: [legacy])
    #expect(single.idMixed && single.wordingMixed && single.patch.isEmpty)
    let shared = PostingDraft(items: [other, other])
    #expect(!shared.idMixed && shared.idText == "sm3" && shared.commonRequired == false && !shared.showWording)
}

@Test("同じ版の保持済み確定履歴は切断時も利用でき、再出力差し替え後の古い履歴はコピーしない")
func postingCopyStaleExport() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let video = try tmp.file("work/main.mov")
    let drt = video.deletingLastPathComponent().appending(path:"main.drt")
    try archiveFixture(drt)
    let work = try await db.saveWork(video:video,info:WorkInfo(video:video))
    let initialVersion = try #require(try await db.versionList().first { $0.id == work })
    _ = try await db.saveVersion(work:work,video:initialVersion.video,name:"完成",drt:drt,editing:work)
    let version = try #require(try await db.versionList().first { $0.id == work })
    let pair = try ExportPair(video:ExportStamp(version.video),timeline:ExportStamp(#require(version.drt)),manual:true)
    let a = try await db.register(tmp.file("source.png"),in:.materials)
    _ = try await db.applyInfo([],posting:[PostingChange(asset:try await postingAsset(db,a),patch:.init(id:"sm123"))])
    var history = UsageHistory(); history.automatic = [use(a,key:"a")]; history.recorded = Date(); history.pair = pair
    let connection = try Database(file:tmp.locations.support.appending(path:"Library.sqlite"))
    let json = String(decoding:try JSONEncoder().encode(history),as:UTF8.self)
    _ = try connection.query("INSERT INTO usage_reports(version,report) VALUES(?,?)",[String(work),json]) { _ in () }
    let confirmed = try await checkOf(db,work,.niconico)
    #expect(confirmed.postingBlocked == nil)
    #expect(try await db.currentPostingCopy(confirmed).ids == "sm123")
    let folder = version.video.deletingLastPathComponent()
    let offline = tmp.root.appending(path:"offline")
    try FileManager.default.moveItem(at:folder,to:offline)
    try await db.refreshUsage()
    let disconnected = try await checkOf(db,work,.niconico)
    #expect(disconnected.warning != nil && disconnected.postingBlocked == nil)
    #expect(try await db.currentPostingCopy(disconnected).ids == "sm123")
    try FileManager.default.moveItem(at:offline,to:folder)
    try Data("different export bytes".utf8).write(to:version.video)
    let stale = try await checkOf(db,work,.niconico)
    #expect(stale.postingBlocked != nil)
    await #expect(throws:PostError.stale) { _ = try await db.currentPostingCopy(stale) }
    await #expect(throws:PostError.stale) { _ = try await db.currentPostingCopy(confirmed) }
    await #expect(throws:PostError.stale) { _ = try await db.postingEditAssets(stale,ids:[a]) }
}

@Test("旧不要の文面を隠したまま保持し、必要にするだけで元文面を利用。混在する旧条件は不要文面を勝手に出さない")
func legacyOptionalWording() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations:tmp.locations)
    let a = try await db.register(tmp.file("optional.png"),in:.materials)
    let b = try await db.register(tmp.file("mixed.png"),in:.materials)
    let video = try tmp.file("main.mov")
    let work = try await db.saveWork(video:video,info:WorkInfo(video:video))
    var optional = licenseFixture(); optional.credit = .optional; optional.wording = "旧不要の文面"; optional.workID = "nc1"
    var secondOptional = optional; secondOptional.wording = "  旧別文面\n"
    var required = licenseFixture(); required.credit = .required; required.wording = "旧必要の文面"; required.workID = "nc2"
    try await db.saveLicense(documented([optional,secondOptional]),for:.asset(a),confirming:true)
    try await db.saveLicense(documented([required,optional]),for:.asset(b),confirming:true)
    try postingHistory([use(a,key:"a"),use(b,key:"b")],version:work,tmp:tmp)
    let before = try await postingAsset(db,a)
    let mixed = try await postingAsset(db,b)
    let beforeBook = try await db.licenses()
    #expect(!before.posting.required && before.posting.wordings == ["旧不要の文面","  旧別文面\n"])
    #expect(before.posting.exportWordings.isEmpty)
    #expect(mixed.posting.required && mixed.posting.wordings == ["旧必要の文面","旧不要の文面"])
    #expect(mixed.posting.exportWordings == ["旧必要の文面"])
    let initial = try await checkOf(db,work,.niconico)
    #expect(initial.postingCopy.credits == "旧必要の文面")
    let unrelated = try #require(try await db.applyInfo(InfoAssist.changes([before],fields:[.note:"関係ないメモ"],filling:false),
        posting:[PostingChange(asset:before,patch:.init(id:"nc9"))]))
    let edited = try await postingAsset(db,a)
    #expect(edited.posting.wordings == before.posting.wordings && !edited.posting.required)
    #expect(try await checkOf(db,work,.niconico).postingCopy.credits == "旧必要の文面")
    try await db.undoEdit(unrelated)
    #expect(try await postingAsset(db,a) == before)
    let draft = PostingDraft(items:[before.posting],patch:.init(required:true))
    #expect(draft.showWording && draft.wordingMixed && draft.patch.wording == nil)
    let toggle = try #require(try await db.applyInfo([],posting:[PostingChange(asset:before,patch:draft.patch)]))
    let reopened = try Catalog(locations:tmp.locations)
    let enabled = try await postingAsset(reopened,a)
    #expect(enabled.posting.required && enabled.posting.wordings == before.posting.wordings)
    #expect(enabled.posting.exportWordings == before.posting.wordings)
    #expect(try await checkOf(reopened,work,.niconico).postingCopy.credits == "旧不要の文面\n旧別文面\n旧必要の文面")
    #expect(try await reopened.licenses().record(.asset(a)) == beforeBook.record(.asset(a)))
    #expect(try await reopened.licenses().record(.asset(b)) == beforeBook.record(.asset(b)))
    try await reopened.undoEdit(toggle)
    #expect(try await postingAsset(reopened,a) == before)
    #expect(try await checkOf(reopened,work,.niconico).postingCopy.credits == "旧必要の文面")
}

@Test("必要・不要と混在の選択状態を区別し、元の選択に戻すと旧文面を変更しない")
func postingRequirementChoice() {
    let old = PostingInfo(ids: ["nc1", "nc2"], required: true, wordings: ["必要", "旧不要"],
                          legacyExportWordings: ["必要"])
    let optional = PostingInfo(ids: ["sm1"], required: false, wordings: ["旧文"])
    var draft = PostingDraft(items: [old])
    #expect(draft.requiredChoice == true && draft.patch.isEmpty)
    draft.chooseRequired(true)
    #expect(draft.patch.isEmpty)
    draft.chooseRequired(false)
    #expect(draft.requiredChoice == false && !draft.showWording)
    let disabled = draft.patch.applying(to: old)
    #expect(disabled.wordings == old.wordings && disabled.ids == old.ids && disabled.exportWordings.isEmpty)
    draft.chooseRequired(true)
    #expect(draft.patch.isEmpty && draft.patch.applying(to: old) == old)
    var mixed = PostingDraft(items: [old, optional], patch: .init(id: "nc3"))
    #expect(mixed.requiredChoice == nil && mixed.patch.required == nil)
    mixed.chooseRequired(false)
    #expect(mixed.requiredChoice == false && mixed.patch.required == false)
    #expect(mixed.patch.applying(to: old).wordings == old.wordings)
    #expect(mixed.patch.applying(to: optional).wordings == optional.wordings)
    #expect(mixed.patch.id == "nc3" && mixed.patch.wording == nil)
    mixed.chooseRequired(true)
    #expect(mixed.requiredChoice == true && mixed.patch.required == true)
    mixed.patch = .init(id: "nc3")
    #expect(mixed.requiredChoice == nil)
    var single = PostingDraft(items: [optional])
    #expect(single.requiredChoice == false && single.patch.isEmpty)
    single.chooseRequired(false)
    #expect(single.patch.isEmpty && single.patch.applying(to: optional) == optional)
    single.chooseRequired(true)
    #expect(single.showWording && single.wordingText == "旧文")
}
