import Foundation
@testable import SozaiCore
import Testing

@Test("右ペイン10欄の実値は型付き完全一致・日付条件へ。引用・記号・複数語・旧複数値とURLを維持")
func registeredDetailFacets() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations:tmp.locations)
    let a = try await db.register(tmp.file("one/a (sample).png"),in:.materials)
    let b = try await db.register(tmp.file("two/b.png"),in:.materials)
    let c = try await db.register(tmp.file("three/c.png"),in:.materials)
    let title = #"表示 "引用" (&&) -後"#
    let tag = #"soft rain "quote" \path"#
    let author = #"作者: 甲 || 乙"#
    let memo = "1行目\n" + #"2行目 "引用" \ path && (-)"#
    let url = "https://example.invalid/a?q=one&keyname=two#part"
    let day = "2026-12-31"
    let wording = "1行\n" + #"credit: "作者" \ path"#
    // keyname は認証パラメータではない。完全一致とブラウザで開く導線を区別する。
    try await db.edit([a],changes:[.title:title,.tags:tag + ", 春",.author:author,.source:url,.acquired:day,.note:memo])
    try await db.edit([b],changes:[.title:title + "追加",.tags:tag + "追加, 春",.author:author + "追加",
                                   .source:url + "x",.acquired:"2026-12-30",.note:memo + "追加"])
    var required = LicenseClause(); required.credit = .required; required.wording = wording; required.workID = "sm1 nc2"
    var optional = LicenseClause(); optional.credit = .optional; optional.wording = "旧不要文"; optional.workID = "nc2"
    var legacy = LicenseRecord(); legacy.clauses = [required,optional]
    try await db.saveLicense(legacy,for:.asset(a),confirming:false)
    let initial = try await db.assets(in:.materials)
    let bItem = try #require(initial.first { $0.id == b })
    _ = try await db.applyInfo([],posting:[PostingChange(asset:bItem,patch:.init(id:"sm10",required:false,wording:wording + "追加"))])
    let items = try await db.assets(in:.materials)
    let item = try #require(items.first { $0.id == a })
    let details = RegisteredMaterialDetails(item)
    #expect(details.fields.map { $0.label } == ["表示名","ファイル名","タグ","作者・配布者","配布元 URL","入手日","メモ","ニコニコ作品ID","クレジット表記","表記文"])
    func field(_ name: String) throws -> RegisteredMaterialDetails.Field { try #require(details.fields.first { $0.label == name }) }
    let source = try #require(try field("配布元 URL").values.first)
    #expect(source.url?.absoluteString == url && source.search?.hasPrefix("source:=") == true)
    let ids = try field("ニコニコ作品ID").values
    #expect(ids.map { $0.text } == ["sm1","nc2"] && ids.allSatisfy { $0.annotation == "旧記録" })
    let credits = try field("表記文").values
    #expect(credits.map { $0.text } == [wording,"旧不要文"])
    #expect(credits[1].annotation?.contains("投稿本文に含めない") == true)
    #expect(try field("クレジット表記").values.first?.annotation == "旧記録")
    for value in details.fields.flatMap(\.values) {
        let query = try #require(details.query(for:value))
        let expected = value.text == "春" ? [a,b] : [a]
        #expect(query.results(in:items).map(\.id) == expected, "facet: \(value.text)")
        #expect(query.chips.count == 1)
        let restored = try JSONDecoder().decode(LibraryQuery.self,from:JSONEncoder().encode(query))
        #expect(restored.results(in:items).map(\.id) == expected)
    }
    let unknown = RegisteredMaterialDetails(try #require(items.first { $0.id == c }))
    #expect(unknown.fields.first { $0.label == "クレジット表記" }?.values.isEmpty == true)
    #expect(details.query(for:RegisteredMaterialDetails.Value("偽",search:"is:star")) == nil)
    var no = LibraryQuery(); no.expression = "creditrequired:no"
    #expect(no.results(in:items).map(\.id) == [b])
    var invalid = LibraryQuery(); invalid.expression = "creditrequired:maybe"
    #expect(invalid.problem != nil)
    for bad in ["file:///tmp/example", "javascript:foo", "https://", "https://user:pw@example.invalid",
                "https://example.invalid/?token=synthetic", "https://example.invalid/%ZZ", "https://example.invalid:99999"] {
        #expect(RegisteredMaterialDetails.publicURL(bad) == nil)
    }
    #expect(RegisteredMaterialDetails.publicURL("http://example.invalid/a%20b") != nil)
}

@Test("要否未登録・旧不明・明示不要を区別し、初回の不要選択を保存・取消。投稿履歴の旧JSON互換")
func registeredDetailRequirement() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations:tmp.locations)
    let a = try await db.register(tmp.file("a.png"),in:.materials)
    let b = try await db.register(tmp.file("b.png"),in:.materials)
    let c = try await db.register(tmp.file("c.png"),in:.materials)
    try await db.saveLicense(LicenseRecord(),for:.asset(b),confirming:false)
    var optional = LicenseRecord(); optional.clauses[0].credit = .optional; optional.clauses[0].wording = "旧文面"
    try await db.saveLicense(optional,for:.asset(c),confirming:false)
    let before = try await db.assets(in:.materials)
    #expect(before.map { $0.posting.creditRequirement } == [.unregistered,.legacyUnregistered,.legacyUnnecessary])
    var draft = PostingDraft(items:[before[0].posting])
    #expect(draft.requiredChoice == nil && !draft.requirementMixed && draft.patch.isEmpty)
    draft.chooseRequired(false)
    #expect(draft.patch.required == false)
    let receipt = try #require(try await db.applyInfo([],posting:[PostingChange(asset:before[0],patch:draft.patch)]))
    let reopened = try Catalog(locations:tmp.locations)
    let updated = try await reopened.assets(in:.materials)
    #expect(updated[0].posting.creditRequirement == .unnecessary && !updated[0].posting.required)
    #expect(updated[2].posting.wordings == ["旧文面"] && updated[2].posting.exportWordings.isEmpty)
    var query = LibraryQuery(); query.expression = "creditrequired:no"
    #expect(query.results(in:updated).map(\.id) == [a,c])
    #expect(PostingDraft(items:[updated[0].posting,updated[1].posting]).requirementMixed)
    try await reopened.undoEdit(receipt)
    #expect(try await reopened.assets(in:.materials) == before)
    let old = Data(#"{"ids":["sm1"],"required":true,"wordings":["旧文面"]}"#.utf8)
    let decoded = try JSONDecoder().decode(PostingInfo.self,from:old)
    #expect(decoded.required && decoded.exportWordings == ["旧文面"])
}

@Test("折りたたみと複数選択では代表に登録値を帰属させず、展開した個別行だけを選ぶ")
func registeredDetailSelection() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = try tmp.file("materials/a.png").deletingLastPathComponent()
    _ = try tmp.file("materials/b.png")
    var folders = LibraryFolders(); try folders.choose(root,for:.materials)
    let db = try Catalog(locations:tmp.locations); try await db.save(folders)
    let first = try await db.scan(.materials)
    let a = first.items[0], b = first.items[1]
    try await db.edit([b.id],changes:[.tags:"match"])
    _ = try await db.createMaterialGroup(members:[a.id,b.id],representative:a.id)
    let scan = try await db.scan(.materials)
    var query = LibraryQuery(); query.expression = "tag:=match"
    let collapsed = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:query)
    var selection = AssetSelection()
    #expect(collapsed.rows.map(\.id) == [a.id])
    #expect(selection.operationTargets(in:collapsed.rows,projection:collapsed).map(\.id) == [b.id])
    #expect(RegisteredMaterialDetails.individual(in:.materials,selection:selection,visible:collapsed.rows,projection:collapsed) == nil)
    let group = try #require(scan.materialGroups.first)
    let expanded = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:query,expanded:[group.record.id])
    selection.select(b.id,in:expanded.rows)
    #expect(RegisteredMaterialDetails.individual(in:.materials,selection:selection,visible:expanded.rows,projection:expanded)?.id == b.id)
    selection.setMultiple(true,in:expanded.rows)
    #expect(RegisteredMaterialDetails.individual(in:.materials,selection:selection,visible:expanded.rows,projection:expanded) == nil)
}

@Test("旧不正URL・日付は文字を保持しリンクや誤検索を作らない。撮影の個別メモと共通メモの検索を区別")
func registeredDetailUnsafeLegacyAndFootage() {
    let file = URL(fileURLWithPath:"/synthetic/one.mp4")
    let legacy = Asset(id:1,library:.footage,file:file,filename:"one.mp4",media:.video,
                       source:"file:///synthetic/a",note:"個別メモ",favorite:false,title:"",tags:"",author:"",
                       acquired:"2026-12-31-invalid")
    var other = Asset(id:2,library:.footage,file:file,filename:"two.mp4",media:.video,
                      source:"",note:"別",favorite:false,title:"",tags:"",author:"",acquired:"2026-12-31")
    var take = TakeInfo(recorded:nil,duration:1,modified:nil,bytes:0)
    take.label.note = "個別メモ"
    other.take = take
    let fields = RegisteredMaterialDetails(legacy)
    let source = fields.fields.first { $0.label == "配布元 URL" }?.values.first
    #expect(source?.text == "file:///synthetic/a" && source?.url == nil && source?.search != nil)
    let date = fields.fields.first { $0.label == "入手日" }?.values.first
    #expect(date?.text == "2026-12-31-invalid" && date?.search == nil)
    let note = fields.fields.first { $0.label == "メモ" }?.values.first
    #expect(note.flatMap { fields.query(for:$0) }?.results(in:[legacy,other]).map { $0.id } == [1])
    var broad = LibraryQuery(); broad.expression = #"memo:="個別メモ""#
    #expect(broad.results(in:[legacy,other]).map { $0.id } == [1,2])
    var exact = LibraryQuery(); exact.expression = "date:=2026-12-31"
    #expect(exact.results(in:[legacy,other]).map { $0.id } == [2])
}
