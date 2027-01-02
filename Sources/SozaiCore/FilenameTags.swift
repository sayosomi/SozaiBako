import Foundation
import SQLite3

public enum FilenameTagError: LocalizedError, Equatable {
    case syntax, unsupported, complex, invalidTags, invalidCapture, stale, unavailable
    public var errorDescription: String? {
        switch self {
        case .syntax: "ファイル名の条件または正規表現が不正です。"
        case .unsupported: "この正規表現の構文は未対応です（先読み・後方参照など）。"
        case .complex: "条件、タグ、対象件数または評価量の上限を超えています。ルールを簡単にしてください。"
        case .invalidTags: "付与するタグを入力してください。引用符と区切り文字も確認してください。"
        case .invalidCapture: "タグには存在するグループの番号（$1、$2 など）を指定してください。文字の $ は $$ と書きます。"
        case .stale: "ルール、原本または台帳が変わりました。もう一度プレビューしてください。"
        case .unavailable: "対象フォルダまたは原本を確認できません。接続してからやり直してください。"
        }
    }
}

public struct FilenameTagRule: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var enabled: Bool
    public var pattern: String
    public var regex: Bool
    public var caseSensitive: Bool
    public var tags: [String]
    // 旧台帳で文字どおりの「$1」などを使っていたルールを維持する。
    private var captureExpansion: Bool?
    public var expandCaptures: Bool {
        get { captureExpansion ?? false }
        set { captureExpansion = newValue }
    }
    public init(id: UUID = UUID(), enabled: Bool = true, pattern: String = "", regex: Bool = false,
                caseSensitive: Bool = false, tags: [String] = [], expandCaptures: Bool = true) {
        self.id = id; self.enabled = enabled; self.pattern = pattern
        self.regex = regex; self.caseSensitive = caseSensitive; self.tags = tags; self.captureExpansion = expandCaptures
    }
}

public struct FilenameTagRules: Codable, Equatable, Sendable {
    public let revision: UUID?
    public let rules: [FilenameTagRule]
    public static let empty = Self(revision: nil, rules: [])
}

/// すべての経路で同一の検証とタグ同値判定を使う。評価は Catalog actor 上で実行する。
struct FilenameTagMatcher: Sendable {
    static let operationBudget = 20_000_000
    let entries: [(rule: FilenameTagRule, expression: FilenameTagRegex?, template: FilenameTagTemplate?)]
    init(_ rules: [FilenameTagRule]) throws {
        guard rules.count <= 32, Set(rules.map(\.id)).count == rules.count else { throw FilenameTagError.complex }
        entries = try rules.map { rule in
            guard !rule.pattern.isEmpty, !rule.pattern.contains("\0") else { throw FilenameTagError.syntax }
            guard rule.pattern.utf8.count <= 256, rule.tags.count <= 16, rule.tags.allSatisfy({ $0.utf8.count <= 1024 }),
                  TagText.display(rule.tags).utf8.count <= 1024 else { throw FilenameTagError.complex }
            guard !rule.tags.isEmpty, TagText.input(TagText.display(rule.tags)) == rule.tags,
                  TagText.stored(TagText.storage(rule.tags)) == rule.tags else { throw FilenameTagError.invalidTags }
            let template = rule.regex && rule.expandCaptures && rule.tags.contains(where: { $0.contains("$") })
                ? try FilenameTagTemplate(rule.tags) : nil
            let expression = rule.regex ? try FilenameTagRegex(rule.pattern, sensitive: rule.caseSensitive,
                                                                references: template?.references ?? []) : nil
            return (rule, expression, template)
        }.filter { $0.rule.enabled }
    }

    func additions(_ filename: String, existing: [String] = [], budget: inout Int) throws -> [String] {
        try evaluate(filename, existing: existing, budget: &budget).additions
    }

    func evaluate(_ filename: String, existing: [String], budget: inout Int) throws -> (matched: Bool, additions: [String]) {
        guard !entries.isEmpty else { return (false, []) }
        var matched = false
        guard filename.utf8.count <= 1024 else { throw FilenameTagError.complex }
        var additions = [String]()
        for entry in entries {
            try Task.checkCancellation()
            let tags: [String]
            if let expression = entry.expression {
                guard let captures = try expression.match(filename, budget: &budget) else { continue }
                tags = try entry.template?.expand(captures, budget: &budget) ?? entry.rule.tags
            } else {
                budget -= (filename.utf8.count + 1) * (entry.rule.pattern.utf8.count + 1)
                guard budget >= 0 else { throw FilenameTagError.complex }
                guard filename.range(of: entry.rule.pattern,
                    options: entry.rule.caseSensitive ? [] : [.caseInsensitive]) != nil else { continue }
                tags = entry.rule.tags
            }
            matched = true
            for tag in tags where !TagText.contains(existing, equivalentTo: tag)
                && !TagText.contains(additions, equivalentTo: tag) { additions.append(tag) }
        }
        return (matched, additions)
    }
}

public struct FilenameTagPreview: Sendable, Equatable {
    public struct Entry: Identifiable, Sendable, Equatable {
        public let id: Int64
        public let file: URL
        public let library: Library
        public let additions: [String]
        let oldTags: String
        let identity: TrashFileIdentity
    }
    public let entries: [Entry]
    let settings: FilenameTagRules
    let folders: LibraryFolders
    public func settingsMatch(_ other: FilenameTagRules) -> Bool { settings == other }
}

extension Catalog {
    public func filenameTagRules() throws -> FilenameTagRules {
        let values = try db.query("SELECT info FROM filename_tag_rules WHERE singleton=1") {
            String(cString: sqlite3_column_text($0, 0))
        }
        guard let value = values.first else { return .empty }
        return try JSONDecoder().decode(FilenameTagRules.self, from: Data(value.utf8))
    }

    public func saveFilenameTagRules(_ rules: [FilenameTagRule], replacing previous: FilenameTagRules) throws -> FilenameTagRules {
        _ = try FilenameTagMatcher(rules)
        let next = FilenameTagRules(revision: UUID(), rules: rules)
        try atomicEdit {
            guard try filenameTagRules() == previous else { throw FilenameTagError.stale }
            let value = String(decoding: try JSONEncoder().encode(next), as: UTF8.self)
            _ = try db.query("INSERT OR REPLACE INTO filename_tag_rules(singleton,info) VALUES(1,?)", [value]) { _ in () }
        }
        return next
    }

    public func validateFilenameTagRule(_ rule: FilenameTagRule) throws {
        _ = try FilenameTagMatcher([rule])
    }

    public func tryFilenameTagRule(_ rule: FilenameTagRule, filename: String) throws -> [String] {
        try filenameTagSample(rule, filename: filename).additions
    }

    public func filenameTagSample(_ rule: FilenameTagRule, filename: String) throws -> (matched: Bool, additions: [String]) {
        guard !filename.isEmpty, filename.utf8.count <= 1024 else { throw FilenameTagError.complex }
        var enabled = rule; enabled.enabled = true
        let matcher = try FilenameTagMatcher([enabled])
        var budget = 4_000_000
        // 入力例でも親パスを条件に使わない。
        return try matcher.evaluate(URL(fileURLWithPath: filename).lastPathComponent, existing: [], budget: &budget)
    }

    struct AutomaticTagContext {
        let matcher: FilenameTagMatcher
        let folders: LibraryFolders
        let excluded: Set<String>
        var enabled: Bool { !matcher.entries.isEmpty || folders.hasFolderTags }

        func additions(_ file: URL, existing: [String] = [], budget: inout Int) throws -> [String] {
            var result = [String]()
            if let location = folders.location(of: file.path), location.root == .materials {
                let options = folders[material: location.path]
                result = options.tags(for: file, in: location.path).filter { !TagText.contains(existing, equivalentTo: $0) }
                if !options.useFilenameRules { return result }
            }
            return try result + matcher.additions(file.lastPathComponent, existing: existing + result, budget: &budget)
        }

        func accepts(_ file: URL, library: Library) -> Bool {
            let media = MediaType(file)
            guard library != .works, [.audio, .image, .video, .project].contains(media),
                  let root = folders.ownerRoot(of: file.path), root.library == library, root.accepts(media),
                  folders.includes(file), !excluded.contains(file.path) else { return false }
            return true
        }
    }

    /// 一括登録の入口で作り、同じ処理の全原本へ渡す。クリップや物理フォルダ単位で上限をリセットしない。
    struct AutomaticTagOperation {
        var context: AutomaticTagContext?
        var budget = FilenameTagMatcher.operationBudget
        var storedPaths: [String: [String]]?
    }

    func automaticTagContext(_ scope: LibraryFolders? = nil, settings: FilenameTagRules? = nil) throws -> AutomaticTagContext {
        let matcher = try FilenameTagMatcher(settings?.rules ?? filenameTagRules().rules)
        let scope = try scope ?? folders()
        var excluded = Set<String>()
        if !matcher.entries.isEmpty || scope.hasFolderTags {
            let versions = try rawVersions()
            let paths = versions.flatMap { [$0.video] + [$0.drt].compactMap { $0 } }
                + (try works().values.flatMap { [$0.cover].compactMap { $0 } + $0.subtitles + $0.related })
            for url in paths {
                excluded.insert(url.path)
                excluded.insert(url.resolvingSymlinksInPath().path)
                if let actual = try? url.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath { excluded.insert(actual) }
            }
        }
        return AutomaticTagContext(matcher: matcher, folders: scope, excluded: excluded)
    }

    /// 現在の原本一覧を読み取るだけ。走査・再登録やタグの更新は行わない。
    public func previewFilenameTags() throws -> FilenameTagPreview {
        let settings = try filenameTagRules()
        let context = try automaticTagContext(settings: settings)
        var entries = [FilenameTagPreview.Entry]()
        var budget = FilenameTagMatcher.operationBudget
        guard context.enabled else {
            return FilenameTagPreview(entries: [], settings: settings, folders: context.folders)
        }
        let marked = Set(try trashMarkers().map(\.file.path))
        for root in [FolderRoot.materials, .footage, .photos] where context.folders.path(for: root) != nil {
            let inventory = Inventory.readRoot(root, folders: context.folders)
            guard inventory.state == .ready, inventory.materialStates.values.allSatisfy({ $0 == .ready }) else { throw FilenameTagError.unavailable }
            let files = Set(inventory.files.map(\.path))
            let known = try assets(in: root.library)
            for asset in known where context.folders.ownerRoot(of: asset.file.path) == root
                && files.contains(asset.file.path) && context.accepts(asset.file, library: asset.library) {
                try Task.checkCancellation()
                let additions = try context.additions(asset.file, existing: asset.tagList, budget: &budget)
                guard !additions.isEmpty else { continue }
                guard !marked.contains(asset.file.path), try trashIdentityAllows(asset.file) else { throw FilenameTagError.stale }
                guard let identity = try? TrashFileIdentity.read(asset.file) else { throw FilenameTagError.unavailable }
                guard entries.count < 10_000 else { throw FilenameTagError.complex }
                entries.append(.init(id: asset.id, file: asset.file, library: asset.library, additions: additions,
                                     oldTags: asset.tags, identity: identity))
            }
        }
        return FilenameTagPreview(entries: entries.sorted { $0.id < $1.id }, settings: settings, folders: context.folders)
    }

    // 設定の変更後も Undo は可能だが、別の原本・所有範囲には適用しない。
    func validateFilenameTagUndo(_ preview: FilenameTagPreview) throws {
        guard try folders() == preview.folders else { throw FilenameTagError.stale }
        for entry in preview.entries {
            guard try recordedArea(entry.file) == entry.library,
                  try trashIdentityAllows(entry.file),
                  (try? TrashFileIdentity.read(entry.file)) == entry.identity else { throw FilenameTagError.stale }
        }
    }

    public func applyFilenameTags(_ preview: FilenameTagPreview) throws -> EditReceipt? {
        guard !preview.entries.isEmpty else { return nil }
        var changes = [AssetChange]()
        try atomicEdit {
            // ルール版・フォルダ・対象全件・原本の実体・従来タグを照合。1件でも違えば全件を中止。
            guard try previewFilenameTags() == preview else { throw FilenameTagError.stale }
            let known = try Dictionary(uniqueKeysWithValues:
                (assets(in: .materials) + assets(in: .footage)).map { ($0.id, $0) })
            for entry in preview.entries {
                guard let asset = known[entry.id], asset.file == entry.file, asset.tags == entry.oldTags,
                      (try? TrashFileIdentity.read(asset.file)) == entry.identity else { throw FilenameTagError.stale }
                var edit = TagEdit(); edit.addTags(entry.additions)
                changes += edit.changes([asset])
            }
            guard try folders() == preview.folders else { throw FilenameTagError.stale }
            try writeChanges(changes)
        }
        return EditReceipt(changes: changes, filenameTagPlan: preview)
    }
}
