import Foundation

public extension MediaType {
    var name: String {
        switch self {
        case .image: "画像"
        case .audio: "音声"
        case .video: "動画"
        case .timeline: "タイムライン"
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

    public init() {}

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.expression == rhs.expression && lhs.sort == rhs.sort
    }

    public init(from decoder: Decoder) throws {
        let saved = try SearchPanel(from: decoder)
        sort = saved.sort
        if let source = saved.expression {
            expression = source
        } else {
            // 旧検索の記号はすべて文字。例「-take」「tag:水」を除外や項目指定に変えない。
            let words = saved.text.split(whereSeparator: \.isWhitespace).map { part in
                part.first == "-" || part.contains(where: { "():\"&|".contains($0) })
                    ? SearchParser.quoted(String(part)) : String(part)
            }
            expression = saved.composing(words.joined(separator: " "))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var saved = panel
        saved.sort = sort
        saved.expression = expression
        saved.text = text
        try saved.encode(to: encoder)
    }

    // 従来の個別フィルタと併用する検索語。検索欄では条件を含む式全体を編集する。
    public var text: String {
        get { clauses(excluding: Set(SearchPanel.Control.allCases)).joined(separator: " ") }
        set {
            var parser = SearchParser(newValue)
            let words = (try? parser.parse())?.conjunct ?? newValue
            expression = panel.composing(words)
        }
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

    private func clauses(excluding omitted: Set<SearchPanel.Control>) -> [String] {
        zip(tree?.clauses ?? [], controls).compactMap { node, control in
            if let control, omitted.contains(control) { return nil }
            return node.conjunct
        }
    }

    // OR 内の条件を書き換えず、式全体に対する AND 条件だけを追加・置換する。
    private mutating func change(_ control: SearchPanel.Control, _ update: (inout SearchPanel) -> Void) {
        guard problem == nil else { return }
        var next = panel
        update(&next)
        var words = clauses(excluding: [control])
        if let token = next.token(control) { words.append(token) }
        expression = words.joined(separator: " ")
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
    public var missingSource: Bool {
        get { panel.missingSource }
        set { change(.source) { $0.missingSource = newValue } }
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
        contains {
            switch $0 {
            case .state(.pending), .state(.latest): true
            default: false
            }
        }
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
                        files: [Int64: SearchFileInfo] = [:]) -> [Asset] {
        guard problem == nil else { return [] }
        if tree == nil && sort == nil && items.first?.library != .works { return items }
        var filter = tree
        if items.first?.library == .footage && expression.contains(where: { "×xXｘＸ".contains($0) }) {
            let normalized = expression.replacingOccurrences(of: #"(?<=\d)\s*[×xXｘＸ]\s*(?=\d)"#, with: "x", options: .regularExpression)
            if normalized != expression {
                var parser = SearchParser(normalized)
                if let parsed = try? parser.parse() { filter = parsed }
            }
        }
        let includeCandidates = contains { if case .state(.candidate) = $0 { return true }; return false }
        func duration(_ item: Asset) -> Double? { item.take?.duration ?? durations[item.id] }
        let matches = items.filter { item in
            if item.library == .works && item.work == nil && !includeCandidates { return false }
            return filter?.matches(SearchRow(item: item, duration: duration(item), info: files[item.id])) ?? true
        }
        guard let sort else { return matches }
        func key(_ item: Asset) -> Double? {
            sort.byLength ? duration(item) : item.take?.resolution?.pixels
        }
        return matches.sorted { left, right in
            guard let a = key(left) else { return false }
            guard let b = key(right) else { return true }
            return sort.ascending ? a < b : a > b
        }
    }
}
