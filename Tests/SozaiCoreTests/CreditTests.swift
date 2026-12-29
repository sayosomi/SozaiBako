import AppKit
@testable import SozaiCore
import Testing

@Test("表記文単位で重複を除き、未確定の使用候補を含めず、親作品の根拠と確認状態を分ける")
func creditProposal() throws {
    let first = licenseFixture()
    var second = first, third = first
    second.wording = "  " + first.wording + "\n"
    third.wording = "別素材の指定表記　" + first.name
    third.parent = .optional
    let entries = [first, second, third].enumerated().map { index, rule in
        let name = "音源\(index)"
        let source = SourceUse(id: name, path: nil, asset: nil, library: nil, reason: nil, count: 1)
        return PublicationItem(source: source, license: documented([rule]), checked: index == 1 ? nil : Date())
    }
    let candidate = SourceUse(id: "候補", path: nil, asset: nil, library: nil, reason: "不明", count: 1)
    let check = PublicationCheck(version: 1, platform: .niconico, warning: nil,
                                 candidates: [candidate], items: entries)
    let proposal = check.proposal
    #expect(proposal.text == first.wording + "\n" + third.wording)
    #expect(proposal.parents.map(\.id) == ["nc123"])
    #expect(proposal.parents.first?.checked == false)
    #expect(proposal.parents.first?.evidence.count == 2)
    #expect(proposal.notes.contains { $0.contains("使用候補 1 件") })
    let youtube = PublicationCheck(version: 1, platform: .youtube, warning: nil, candidates: [], items: entries)
    #expect(youtube.proposal.parents.isEmpty)
    let pending = PublicationCheck(version: 1, platform: .niconico, warning: nil, candidates: [candidate], items: [])
    #expect(pending.proposal.text.isEmpty && pending.proposal.parents.isEmpty)
}

@Test("投稿先別の編集を保存し、条件変更後の再生成で元の案を上書きしない")
func draftIsolation() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    let video = try tmp.file("動画.mov")
    let id = try await db.saveWork(video: video, info: WorkInfo(video: video))
    let asset = try await db.register(tmp.file("雪.png"), in: .materials)
    try await db.editUsage(id, action: .use(asset))
    var record = documented()
    try await db.saveLicense(record, for: .asset(asset), confirming: true)
    let before = try await checkOf(db, id, .youtube).proposal.text
    let draft = CreditDraft(text: "手で編集\n" + before, generated: before)
    try await db.saveDraft(draft, version: id, platform: .youtube)
    record.clauses[0].wording = "更新版"
    try await db.saveLicense(record, for: .asset(asset), confirming: false)
    let next = try Catalog(locations: tmp.locations)
    #expect(try await checkOf(next, id, .youtube).proposal.text == "更新版")
    #expect(try await next.creditDraft(version: id, platform: .youtube) == draft)
    #expect(try await next.creditDraft(version: id, platform: .x) == nil)
}

@Test("専用のペーストボードに日本語の表記をコピーし、空の案では既存の内容を消さない")
@MainActor
func copyCredits() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let text = "試験用　音声\n試験用　背景"
    #expect(CreditCopy.put(text, on: board))
    #expect(!CreditCopy.put("  ", on: board))
    #expect(board.string(forType: .string) == text)
}
