import Foundation

/// 個々の登録値だけを表示・検索に渡す。組の代表や複数選択からは作らない。
public struct RegisteredMaterialDetails: Equatable, Sendable {
    public struct Value: Equatable, Sendable {
        public let text: String
        public let search: String?
        public let url: URL?
        public let annotation: String?

        init(_ text: String, search: String? = nil, url: URL? = nil, annotation: String? = nil) {
            self.text = text; self.search = search; self.url = url; self.annotation = annotation
        }
    }

    public struct Field: Equatable, Sendable {
        public let label: String
        public let values: [Value]
        public let emptyLabel: String
    }

    public let asset: Int64
    public let library: Library
    public let fields: [Field]

    public static func individual(in library: Library, selection: AssetSelection,
                                  visible: [Asset], projection: MaterialGroupProjection? = nil) -> Asset? {
        guard library != .works, !selection.multiple else { return nil }
        let rows = selection.items(in: visible)
        let targets = selection.operationTargets(in: visible, projection: projection)
        guard rows.count == 1, targets.count == 1, let row = rows.first,
              let item = targets.first, row.id == item.id, item.library == library,
              projection?.collapsed[row.id] == nil else { return nil }
        return item
    }

    public init(_ item: Asset) {
        asset = item.id
        library = item.library
        let posting = item.posting
        let requirement = posting.creditRequirement
        func values(_ field: String, _ text: [String], annotation: String? = nil) -> [Value] {
            text.filter { $0.contains(where: { !$0.isWhitespace }) }.map {
                Value($0, search: field + ":=" + SearchParser.quoted($0), annotation: annotation)
            }
        }
        func field(_ label: String, _ values: [Value], empty: String = "未登録") -> Field {
            Field(label: label, values: values, emptyLabel: empty)
        }
        let source = values("source", [item.source]).map {
            let url = Self.publicURL($0.text)
            return Value($0.text, search: $0.search, url: url, annotation: url == nil ? "URLを開けません" : nil)
        }
        let dates = values("date", [item.acquired]).map { value in
            let valid = (try? AssetField.acquired.normalized(value.text)) == value.text
            return Value(value.text, search: valid ? value.search : nil,
                         annotation: valid ? nil : "日付形式が不明")
        }
        let wording = posting.wordings.filter { $0.contains(where: { !$0.isWhitespace }) }.map { word in
            let notes = [posting.hasLegacyWordings ? "旧記録" : nil,
                         posting.exportWordings.contains(word) ? nil : "投稿本文に含めない"].compactMap { $0 }
            return Value(word, search: "credit:=" + SearchParser.quoted(word),
                         annotation: notes.isEmpty ? nil : notes.joined(separator: "・"))
        }
        let required = requirement.choice.map { choice in
            Value(choice ? "必要" : "不要", search: "creditrequired:" + (choice ? "yes" : "no"),
                  annotation: requirement == .legacyRequired || requirement == .legacyUnnecessary ? "旧記録" : nil)
        }.map { [$0] } ?? []
        fields = [
            field("表示名", values("title", [item.title]), empty: "未登録（ファイル名を表示）"),
            field("ファイル名", values("file", [item.file.lastPathComponent])),
            field("タグ", values("tag", item.tagList)),
            field("作者・配布者", values("author", [item.author])),
            field("配布元 URL", source),
            field("入手日", dates),
            field("メモ", values("note", [item.note])),
            field("ニコニコ作品ID", values("niconico", posting.ids, annotation: posting.hasLegacyIDs ? "旧記録" : nil)),
            field("クレジット表記", required, empty: requirement.label),
            field("表記文", wording)
        ]
    }

    /// URLを開く操作と同一配布元検索を分け、認証情報等を含む旧値はリンクにしない。
    static func publicURL(_ text: String) -> URL? {
        guard !text.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
              !text.contains("\\"),
              (try? AssetField.source.normalized(text)) == text,
              let parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              let url = parts.url else { return nil }
        // URLComponents は不正な % も自動エスケープするため元の入力を確認する。
        let bytes = Array(text.utf8)
        for index in bytes.indices where bytes[index] == 37 {
            guard index + 2 < bytes.count, bytes[(index + 1)...(index + 2)].allSatisfy({
                (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
            }) else { return nil }
        }
        return url
    }

    public func contains(_ value: Value) -> Bool {
        fields.contains { $0.values.contains(value) }
    }

    public func query(for value: Value) -> LibraryQuery? {
        guard contains(value), let expression = value.search else { return nil }
        var next = LibraryQuery()
        next.expression = expression
        return next.problem == nil ? next : nil
    }
}
