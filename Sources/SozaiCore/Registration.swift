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

public enum RegistrationError: Error { case empty, unchanged, assigned, outdated }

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

    @discardableResult
    public mutating func add(_ text: String, resolving: (String) -> String = { $0 }) -> Bool {
        guard let names = TagText.input(text), !names.isEmpty else { return false }
        for tag in names { addTag(resolving(tag)) }
        return true
    }

    /// 候補ボタンの既存タグは再解析しない。
    public mutating func addTag(_ tag: String) {
        guard !tag.isEmpty, !TagText.contains(tags, equivalentTo: tag) else { return }
        tags.append(tag)
    }

    func changes(_ items: [Asset]) throws -> [AssetChange] {
        let source = try AssetField.source.normalized(fields[.source] ?? "")
        let author = try AssetField.author.normalized(fields[.author] ?? "")
        let memo = try AssetField.note.normalized(fields[.note] ?? "")
        let date = try AssetField.acquired.normalized(fields[.acquired] ?? "")
        let input: [AssetField: String] = [.source: source, .author: author, .note: memo, .acquired: date]
        if grouped && sameURL && source.isEmpty { throw InfoError.source }
        let hasTerms = grouped && !(terms + (sameURL ? "" : termsURL)).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard !items.isEmpty, !source.isEmpty || !author.isEmpty || !tags.isEmpty || !memo.isEmpty || hasTerms || !posting.isEmpty ||
            items.allSatisfy({ !$0.tags.isEmpty || !$0.source.isEmpty || !$0.author.isEmpty || !$0.note.isEmpty })
        else { throw RegistrationError.empty }
        return items.compactMap { item in
            var values = InfoAssist.changes([item], fields: input, filling: true).first?.fields ?? [:]
            let old = item.tagList
            var additions = [String]()
            for name in tags where !TagText.contains(old, equivalentTo: name) &&
                !TagText.contains(additions, equivalentTo: name) {
                additions.append(name)
            }
            if !additions.isEmpty { values[.tags] = TagText.storage(old + additions) }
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
    // 別の取り込み後にも下書きを再開できる。対象のフォルダ・取込回・原本は保存と取消の両方で照合する。
    private func validateBatch(_ items: [Asset], undo: Bool = false) throws {
        let scope = try folders()
        guard Set(items.map(\.id)).count == items.count
        else { throw RegistrationError.outdated }
        for item in items {
            try Task.checkCancellation()
            guard item.library == .materials, let entry = item.arrival,
                  let (type, root) = scope.location(of: item.file.path), type == .materials, scope.includes(item.file) else { throw RegistrationError.outdated }
            let rows = try db.query("""
                SELECT asset FROM inbox JOIN inbox_roots ON folder=inbox_roots.id JOIN assets ON asset=assets.id
                WHERE folder=? AND asset=? AND batch=? AND inbox_roots.path=? AND area='materials' AND assets.path=?
                AND (?='undo' OR (source=? AND author=? AND note=? AND tags=? AND acquired=?))
                """, [String(entry.folder), String(item.id), entry.batch, root, item.file.path, undo ? "undo" : "save",
                      item.source, item.author, item.note, item.tags, item.acquired]) { sqlite3_column_int64($0, 0) }
            guard rows.first == item.id else { throw RegistrationError.outdated }
        }
    }

    /// 個別の情報と配布セットを一度に確定。既存の個別条件には触れない。
    public func registerBatch(_ form: Registration, items: [Asset]) throws -> EditReceipt {
        var affected = items
        var changes = [AssetChange]()
        var postingReceipts = [PostingReceipt]()
        let group = form.grouped ? form.name.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        var created = false
        var revision: UUID?
        try atomicEdit {
            // 変更しない項目も含めて台帳と一致した場合だけ、入力済みの情報を登録の根拠にする。
            try validateBatch(items)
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
            } else {
                let changed = Set(changes.map { $0.asset.id } + postingReceipts.map(\.asset))
                guard !changed.isEmpty else { throw RegistrationError.unchanged }
                affected = items.filter { changed.contains($0.id) }
            }
            for item in affected where item.arrival?.notify == true {
                if let entry = item.arrival { try deferIntake(entry); break }
            }
        }
        let registration = RegistrationReceipt(items: affected, group: group, revision: revision, created: created)
        return EditReceipt(changes: changes, registration: registration, posting: postingReceipts)
    }

    func undoRegistration(_ receipt: RegistrationReceipt) throws {
        try validateBatch(receipt.items, undo: true)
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
