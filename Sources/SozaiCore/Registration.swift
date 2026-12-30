import Foundation
import SQLite3

public struct RegistrationSelection: Sendable {
    public private(set) var selected: Set<Int64>
    public let ids: [Int64]
    private var anchor: Int?

    public init(_ assets: [Asset]) {
        ids = assets.map(\.id)
        selected = Set(ids)
    }

    public func keeping(_ assets: [Asset]) -> Self {
        var result = Self(assets)
        result.selected = selected.intersection(result.ids)
        return result
    }

    public mutating func toggle(_ index: Int, range: Bool = false) {
        guard ids.indices.contains(index) else { return }
        if range, let anchor {
            let span = ids[min(index, anchor)...max(index, anchor)]
            if selected.contains(ids[anchor]) { selected.formUnion(span) }
            else { selected.subtract(span) }
        } else {
            if !selected.insert(ids[index]).inserted { selected.remove(ids[index]) }
            anchor = index
        }
    }

    public mutating func selectAll(_ all: Bool) {
        selected = all ? Set(ids) : []
        anchor = nil
    }

    public mutating func invert() {
        selected.formSymmetricDifference(ids)
        anchor = nil
    }
}

public enum RegistrationError: Error { case empty, assigned, outdated }

public struct Registration: Sendable {
    public var fields: [AssetField: String] = [.acquired: InfoAssist.day(0)]
    public var tags = [String]()
    public var posting = PostingPatch()
    public var grouped = false
    public var name = ""
    public var sameURL = false
    public var termsURL = ""
    public var terms = ""
    public init() {}

    public mutating func add(_ text: String) {
        for value in text.components(separatedBy: CharacterSet(charactersIn: ",，、\n")) {
            let tag = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tag.isEmpty, !tags.contains(where: {
                $0.compare(tag, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
            }) else { continue }
            tags.append(tag)
        }
    }

    func changes(_ items: [Asset]) throws -> [AssetChange] {
        let source = try AssetField.source.normalized(fields[.source] ?? "")
        let author = try AssetField.author.normalized(fields[.author] ?? "")
        let memo = try AssetField.note.normalized(fields[.note] ?? "")
        _ = try AssetField.acquired.normalized(fields[.acquired] ?? "")
        if grouped && sameURL && source.isEmpty { throw InfoError.source }
        let hasTerms = grouped && !(terms + (sameURL ? "" : termsURL)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !items.isEmpty, !source.isEmpty || !author.isEmpty || !tags.isEmpty || !memo.isEmpty || hasTerms || !posting.isEmpty ||
            items.allSatisfy({ !$0.tags.isEmpty || !$0.source.isEmpty || !$0.author.isEmpty || !$0.note.isEmpty })
        else { throw RegistrationError.empty }
        return items.compactMap { item in
            var values = InfoAssist.changes([item], fields: fields, filling: true).first?.fields ?? [:]
            let old = item.tagList
            let additions = tags.filter { name in
                !old.contains { $0.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame }
            }
            if !additions.isEmpty { values[.tags] = (old + additions).joined(separator: ", ") }
            return values.isEmpty ? nil : AssetChange(item, values)
        }
    }
}

struct RegistrationReceipt: Sendable {
    let items: [Asset]
    let group: String?
    let revision: UUID?
    let created: Bool
}

extension Catalog {
    private func markPending(_ items: [Asset], pending: Bool) throws {
        guard let root = try folders().paths[.materials] else { throw RegistrationError.outdated }
        for item in items {
            try Task.checkCancellation()
            guard item.library == .materials, let entry = item.arrival, entry.pending else {
                throw RegistrationError.outdated
            }
            let rows = try db.query("""
                UPDATE inbox SET pending=? WHERE folder=? AND asset=? AND batch=? AND pending=?
                AND folder IN (SELECT id FROM inbox_roots WHERE path=?)
                AND asset IN (
                    SELECT id FROM assets WHERE area='materials' AND path=?
                    AND (?='undo' OR (source=? AND author=? AND note=? AND tags=? AND acquired=?))
                )
                RETURNING asset
                """, [pending ? "1" : "0", String(entry.folder), String(item.id), entry.batch,
                      pending ? "0" : "1", root, item.file.path, pending ? "undo" : "register",
                      item.source, item.author, item.note, item.tags, item.acquired]) { sqlite3_column_int64($0, 0) }
            guard rows.first == item.id else { throw RegistrationError.outdated }
        }
    }

    /// 登録待ち・個別の情報・配布セットを一度に確定。既存の個別条件には触れない。
    public func registerBatch(_ form: Registration, items: [Asset]) throws -> EditReceipt {
        var changes = [AssetChange]()
        var postingReceipts = [PostingReceipt]()
        let group = form.grouped ? form.name.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        var created = false
        var revision: UUID?
        try atomicEdit {
            // 変更しない項目も含めて台帳と一致した場合だけ、入力済みの情報を登録の根拠にする。
            try markPending(items, pending: false)
            changes = try form.changes(items)
            try writeChanges(changes)
            postingReceipts = try writePosting(items.map { PostingChange(asset: $0, patch: form.posting) })
            if let group {
                guard !group.isEmpty, !group.contains("\0") else { throw LicenseError.invalidSet }
                let book = try licenses()
                guard items.allSatisfy({ book.memberships[$0.id] == nil }) else { throw RegistrationError.assigned }
                let key = LicenseKey.group(group)
                var record = LicenseRecord()
                record.clauses[0].url = form.sameURL ? (form.fields[.source] ?? "") : form.termsURL
                record.clauses[0].terms = form.terms
                try record.prepare(previous: nil, confirming: false)
                if let existing = book.record(key) {
                    // 同じセットの残りを登録する場合も、条件・出典の異なるセットに混ぜない。
                    let members = Set(book.memberships.filter { $0.value == group }.keys)
                    let combined = members.union(items.map(\.id))
                    let sources = try assets(in: .materials).filter { combined.contains($0.id) }
                    guard !members.isEmpty, sources.count == combined.count,
                          sources.allSatisfy({ $0.source == sources.first?.source && $0.author == sources.first?.author }),
                          existing.state == .unknown, existing.clauses == record.clauses, existing.date.isEmpty
                    else { throw LicenseError.duplicateSet }
                    revision = existing.revision
                } else {
                    let value = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
                    _ = try db.query("INSERT INTO licenses(key,info) VALUES(?,?)", [key.raw, value]) { _ in () }
                    created = true
                    revision = record.revision
                }
                try linkSet(items.map(\.id), name: group)
            }
            for item in items where item.arrival?.notify == true {
                if let entry = item.arrival { try deferIntake(entry); break }
            }
        }
        let registration = RegistrationReceipt(items: items, group: group, revision: revision, created: created)
        return EditReceipt(changes: changes, registration: registration, posting: postingReceipts)
    }

    func undoRegistration(_ receipt: RegistrationReceipt) throws {
        try markPending(receipt.items, pending: true)
        guard let name = receipt.group else { return }
        let key = LicenseKey.group(name)
        let book = try licenses()
        let members = Set(book.memberships.filter { $0.value == name }.keys)
        let ids = Set(receipt.items.map(\.id))
        guard let record = book.record(key), record.revision == receipt.revision,
              receipt.created ? members == ids : members.isSuperset(of: ids)
        else { throw RegistrationError.outdated }
        try linkSet(Array(ids), name: nil)
        if receipt.created {
            _ = try db.query("DELETE FROM licenses WHERE key=?", [key.raw]) { _ in () }
        }
    }
}
