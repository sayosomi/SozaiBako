import Foundation

public extension MediaType {
    var name: String {
        switch self {
        case .image: "画像"
        case .audio: "音声"
        case .video: "動画"
        case .timeline: "タイムライン"
        case .project: "編集元"
        case .other: "その他"
        }
    }
}

public struct LibraryQuery: Equatable, Codable, Sendable {
    private var panel = SearchPanel()
    private var tree: SearchNode?
    private var controls = [SearchPanel.Control?]()
    public private(set) var problem: String?
    public var sort: LibrarySort?
    public var materialFolder: String?

    public init() {}

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.expression == rhs.expression && lhs.sort == rhs.sort && lhs.materialFolder == rhs.materialFolder
    }

    public init(from decoder: Decoder) throws {
        let saved = try SearchPanel(from: decoder)
        materialFolder = saved.materialFolder
        sort = saved.sort
        if let source = saved.expression {
            expression = source
        } else {
            expression = saved.composing(SearchParser.literalWords(saved.text))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var saved = panel
        saved.materialFolder = materialFolder
        saved.sort = sort
        saved.expression = expression
        saved.text = text
        try saved.encode(to: encoder)
    }

    // 履歴の素材選択欄と旧版の検索語は記号も文字として扱う。検索画面だけが式全体を編集する。
    public var text: String {
        get {
            zip(tree?.clauses ?? [], controls).compactMap { node, control -> String? in
                guard control == nil else { return nil }
                if case .term(_, .text(nil, let value, _)) = node { return value }
                return node.conjunct
            }.joined(separator: " ")
        }
        set { expression = panel.composing(SearchParser.literalWords(newValue)) }
    }

    public var expression: String {
        get { panel.expression ?? "" }
        set {
            panel = SearchPanel()
            panel.expression = newValue
            var parser = SearchParser(newValue)
            do {
                tree = try parser.parse()
                problem = nil
            } catch {
                tree = nil
                problem = (error as? SearchProblem)?.message ?? "検索式を確認してください"
            }
            controls = (tree?.clauses ?? []).map { panel.project($0) }
        }
    }

    public var chips: [SearchChip] {
        var chips = [SearchChip]()
        tree?.chips(into: &chips)
        return chips
    }

    public mutating func removeChip(_ id: Int) {
        var position = 0
        expression = tree?.removing(id, position: &position)?.rendered ?? ""
    }

    private func clauses(excluding omitted: SearchPanel.Control) -> [String] {
        zip(tree?.clauses ?? [], controls).compactMap { node, control in
            if control == omitted { return nil }
            return node.conjunct
        }
    }

    // OR 内の条件を書き換えず、式全体に対する AND 条件だけを追加・置換する。
    private mutating func change(_ control: SearchPanel.Control, _ update: (inout SearchPanel) -> Void) {
        guard problem == nil else { return }
        var next = panel
        update(&next)
        var words = clauses(excluding: control)
        if let token = next.token(control) { words.append(token) }
        expression = words.joined(separator: " ")
    }

    /// UI は通常1条件を選ぶ。手入力の AND は全て表示し、解除は選んだ条件だけを外す。
    public var companionFilters: Set<CompanionFilter> { panel.companionFilters ?? [] }

    public mutating func toggleCompanionFilter(_ filter: CompanionFilter) {
        var selected = companionFilters
        if selected.remove(filter) == nil { selected = [filter] }
        change(.companion) { $0.companionFilters = selected }
    }

    public mutating func clearCompanionFilters() {
        change(.companion) { $0.companionFilters = nil }
    }

    public var type: MediaType? {
        get { panel.type }
        set { change(.type) { $0.type = newValue } }
    }
    public var favoritesOnly: Bool {
        get { panel.favoritesOnly }
        set { change(.favorites) { $0.favoritesOnly = newValue } }
    }
    public var inbox: InboxFilter? {
        get { panel.inbox }
        set { change(.inbox) { $0.inbox = newValue } }
    }
    public var missingFields: Set<MaterialField> { panel.missingFields }

    public mutating func setMissing(_ field: MaterialField, _ enabled: Bool) {
        change(.missing) { panel in
            if enabled { panel.missingFields.insert(field) }
            else { panel.missingFields.remove(field) }
        }
    }

    public var missingSource: Bool {
        get { missingFields.contains(.source) }
        set { setMissing(.source, newValue) }
    }
    public var takeMark: TakeMark? {
        get { panel.takeMark }
        set { change(.mark) { $0.takeMark = newValue } }
    }
    public var atLeast: Double? {
        get { panel.atLeast }
        set { change(.length) { $0.atLeast = newValue } }
    }
    public var shorterThan: Double? {
        get { panel.shorterThan }
        set { change(.length) { $0.shorterThan = newValue } }
    }
    public var resolutions: Set<VideoResolution>? {
        get { panel.resolutions }
        set { change(.resolution) { $0.resolutions = newValue } }
    }
    public var workFilter: WorkFilter? {
        get { panel.workFilter }
        set { change(.work) { $0.workFilter = newValue } }
    }
    public var usage: UsageFilter? {
        get { panel.usage }
        set { change(.usage) { $0.usage = newValue } }
    }
    public var needsLicense: Bool? {
        get { panel.needsLicense }
        set { change(.license) { $0.needsLicense = newValue } }
    }
    public var uncheckedPlatform: Platform? {
        get { panel.uncheckedPlatform }
        set { change(.platform) { $0.uncheckedPlatform = newValue } }
    }
    public var lengthRange: LengthRange {
        get { LengthRange(lower: atLeast, upper: shorterThan) }
        set { change(.length) { $0.atLeast = newValue.lower; $0.shorterThan = newValue.upper } }
    }

    private func contains(_ test: (SearchPredicate) -> Bool) -> Bool {
        tree?.contains(test) == true
    }

    public var filtersInbox: Bool {
        contains { if case .state(.latest) = $0 { return true }; return false }
    }

    public var hasLengthFilter: Bool {
        contains { if case .number("duration", _) = $0 { return true }; return false }
    }
    public var needsDuration: Bool { hasLengthFilter || sort?.byLength == true }
    public var needsBytes: Bool {
        contains { if case .number("size", _) = $0 { return true }; return false }
    }
    public var needsDimensions: Bool {
        contains {
            switch $0 {
            case .resolution, .standard, .number("width", _), .number("height", _): true
            default: false
            }
        }
    }
    var timeDependent: Bool {
        contains { if case .state(.recent) = $0 { return true }; return false }
    }

    public func results(in items: [Asset], durations: [Int64: Double] = [:],
                        files: [Int64: SearchFileInfo] = [:], activeVersions: [Int64: Int64] = [:]) -> [Asset] {
        guard problem == nil else { return [] }
        if tree == nil && materialFolder == nil && sort == nil && items.first?.library != .works { return items }
        let includeCandidates = contains { if case .state(.candidate) = $0 { return true }; return false }
        func duration(_ item: Asset) -> Double? { item.take?.duration ?? durations[item.id] }
        let matches = items.filter { item in
            if let materialFolder, item.materialFolder != materialFolder { return false }
            if item.library == .works && item.work == nil && !includeCandidates { return false }
            return tree?.matches(SearchRow(item: item, duration: duration(item), info: files[item.id], activeVersion: activeVersions[item.id])) ?? true
        }
        guard let sort else { return matches }
        func key(_ item: Asset) -> Double? {
            sort.byLength ? duration(item) : item.take?.resolution?.pixels
        }
        let photoRemainder = sort.byLength && items.first?.library == .footage
            ? matches.filter { $0.media == .image } : []
        let sortable = photoRemainder.isEmpty ? matches : matches.filter { $0.media != .image }
        return sortable.sorted { left, right in
            guard let a = key(left) else { return false }
            guard let b = key(right) else { return true }
            return sort.ascending ? a < b : a > b
        } + photoRemainder
    }
}
