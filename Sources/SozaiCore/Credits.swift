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
