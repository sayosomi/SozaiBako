import AppKit
import SQLite3

public struct ParentCandidate: Equatable, Identifiable, Sendable {
    public let id: String
    public internal(set) var evidence: [String]
    public internal(set) var checked: Bool
}

public struct CreditProposal: Equatable, Sendable {
    public let text: String
    public let parents: [ParentCandidate]
    public let notes: [String]
}

public extension PublicationCheck {
    var proposal: CreditProposal {
        var texts = [String](), parents = [ParentCandidate](), notes = [String]()
        func appendUnique(_ text: String, to list: inout [String]) {
            if !text.isEmpty && !list.contains(text) { list.append(text) }
        }
        if let warning { notes.append(warning) }
        if !candidates.isEmpty { notes.append("使用候補 \(candidates.count) 件は案に含めていません。") }
        if !outstanding.isEmpty { notes.append("投稿先の条件が未確認の素材が \(outstanding.count) 件あります。") }
        for item in items {
            let title = item.source.name
            if let posting = item.posting {
                if posting.required {
                    for wording in posting.exportWordings { appendUnique(wording.trimmingCharacters(in: .whitespacesAndNewlines), to: &texts) }
                    if posting.exportWordings.allSatisfy({ $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { appendUnique(title + " · 表記文が未入力", to: &notes) }
                }
                if platform == .niconico {
                    for id in posting.ids {
                        if let index = parents.firstIndex(where: { $0.id == id }) {
                            appendUnique(title, to: &parents[index].evidence)
                            parents[index].checked = parents[index].checked && item.checked != nil
                        } else { parents.append(ParentCandidate(id: id, evidence: [title], checked: item.checked != nil)) }
                    }
                }
                continue
            }
            guard let record = item.license else { appendUnique(title + " · 利用条件なし", to: &notes); continue }
            for rule in record.clauses {
                let line = rule.wording.trimmingCharacters(in: .whitespacesAndNewlines)
                if rule.credit != .optional {
                    appendUnique(line, to: &texts)
                    if line.isEmpty { appendUnique(title + " · 表記文が未入力", to: &notes) }
                    if rule.credit != .required { appendUnique(title + " · 表記 " + rule.credit.rawValue, to: &notes) }
                }
                guard platform == .niconico, rule.parent != .optional else { continue }
                let id = rule.workID.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty else { appendUnique(title + " · 親作品 ID が未入力", to: &notes); continue }
                let checked = item.checked != nil && rule.parent == .required
                let evidence = [title, rule.name, rule.parent.rawValue, rule.url, rule.terms, rule.evidence]
                    .filter { !$0.isEmpty }.joined(separator: " · ")
                if let index = parents.firstIndex(where: { $0.id == id }) {
                    appendUnique(evidence, to: &parents[index].evidence)
                    parents[index].checked = parents[index].checked && checked
                } else { parents.append(ParentCandidate(id: id, evidence: [evidence], checked: checked)) }
            }
        }
        return CreditProposal(text: texts.joined(separator: "\n"), parents: parents, notes: notes)
    }
}

public struct CreditDraft: Codable, Equatable, Sendable {
    public let text: String
    public let generated: String
    public init(text: String, generated: String) {
        self.text = text
        self.generated = generated
    }
}

extension Catalog {
    public func creditDraft(version: Int64, platform: Platform) throws -> CreditDraft? {
        try db.query("SELECT info FROM credit_drafts WHERE version=? AND platform=?",
                     [String(version), platform.rawValue]) { row in
            let text = String(cString: sqlite3_column_text(row, 0))
            return try JSONDecoder().decode(CreditDraft.self, from: Data(text.utf8))
        }.first
    }

    public func saveDraft(_ draft: CreditDraft, version: Int64, platform: Platform) throws {
        let value = String(decoding: try JSONEncoder().encode(draft), as: UTF8.self)
        let rows = try db.query("""
            INSERT OR REPLACE INTO credit_drafts(version,platform,info)
            SELECT id,?,? FROM versions WHERE id=? RETURNING version
            """, [platform.rawValue, value, String(version)]) { sqlite3_column_int64($0, 0) }
        guard rows.first == version else { throw CatalogError.unknownRecord }
    }
}

public enum CreditCopy {
    @MainActor
    public static func put(_ text: String, on board: NSPasteboard) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        board.clearContents()
        return board.setString(text, forType: .string)
    }
}

/// 投稿用本文は編集済みの保存案とは独立し、確定した登録素材の現在の値だけを集計する。
public struct PostingCopy: Equatable, Sendable {
    public let ids: String
    public let credits: String
}

public extension PublicationCheck {
    var postingCopy: PostingCopy {
        let confirmed = items.filter { $0.source.reason == nil && $0.source.asset != nil }.compactMap(\.posting)
        return PostingCopy(ids: PostingInfo.unique(confirmed.flatMap(\.ids)).joined(separator: " "),
                           credits: PostingInfo.unique(confirmed.flatMap(\.exportWordings)
                               .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }).joined(separator: "\n"))
    }
}

extension Catalog {
    public func currentPostingCopy(_ expected: PublicationCheck) throws -> PostingCopy {
        guard expected.platform == .niconico,
              let current = try versionList().first(where: { $0.id == expected.version })?.checks[.niconico],
              current == expected, current.postingBlocked == nil else { throw PostError.stale }
        return current.postingCopy
    }

    /// 使用素材の選択は履歴編集とは独立。確定した ID のみ情報編集に渡す。
    public func postingEditAssets(_ expected: PublicationCheck, ids: Set<Int64>) throws -> [Asset] {
        guard !ids.isEmpty, let current = try versionList().first(where: { $0.id == expected.version })?.checks[expected.platform],
              current == expected, current.postingBlocked == nil else { throw PostError.stale }
        let ordered = current.items.filter { $0.source.reason == nil && $0.posting != nil }
            .compactMap(\.source.asset).filter { ids.contains($0) }
        var seen = Set<Int64>()
        let targets = ordered.filter { seen.insert($0).inserted }
        guard Set(targets) == ids else { throw PostError.stale }
        let items = try recordedAssets(in: .materials) + assets(in: .footage)
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let result = targets.compactMap { byID[$0] }
        guard result.count == targets.count else { throw PostError.stale }
        return result
    }
}
