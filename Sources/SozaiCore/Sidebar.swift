import Foundation

public enum SideItem: Hashable, Codable, Sendable {
    case library, kinds, searches, companions
    case saved(UUID)
    case inbox(InboxFilter)
    case all, favorites, missing, kind(MediaType)
    case mark(TakeMark), work(WorkFilter), usage(UsageFilter), companion(CompanionFilter)

    public var parent: SideItem? {
        switch self {
        case .library, .kinds, .searches, .companions: nil
        case .saved: .searches
        case .companion: .companions
        case .all, .inbox, .favorites, .missing, .mark, .work, .usage: .library
        case .kind: .kinds
        }
    }
}

/// 表示順と非表示の指定だけを保存する。検索条件や素材そのものは持たない。
public struct SidebarLayout: Codable, Equatable, Sendable {
    private var order: [SideItem: [SideItem]] = [:]
    private var groups: [SideItem] = []
    public var hidden = Set<SideItem>()

    public init() {}

    public func arranged(_ list: [SideItem], visibleOnly: Bool = true) -> [SideItem] {
        let stored = list.first?.parent.flatMap { order[$0] } ?? groups
        var remaining = Set(list)
        return (stored + list).filter { remaining.remove($0) != nil && (!visibleOnly || !hidden.contains($0)) }
    }

    @discardableResult
    public mutating func move(_ source: SideItem, to target: SideItem, among items: [SideItem]) -> Bool {
        var rows = arranged(items, visibleOnly: false)
        guard source != target, source.parent == target.parent,
              let from = rows.firstIndex(of: source), let to = rows.firstIndex(of: target) else { return false }
        rows.insert(rows.remove(at: from), at: to)
        if let group = source.parent { order[group] = rows } else { groups = rows }
        return true
    }
}

/// 選択や入力のたびに保存済み検索を再実行しない。一覧が新しくなったら集計も作り直す。
public struct SidebarCounts {
    private let items: [Asset]
    private var totals = [SideItem: (query: LibraryQuery, count: Int)]()

    private let durations: [Int64: Double]
    private let files: [Int64: SearchFileInfo]
    private let activeVersions: [Int64: Int64]

    public init(_ items: [Asset], durations: [Int64: Double] = [:], files: [Int64: SearchFileInfo] = [:],
                activeVersions: [Int64: Int64] = [:]) {
        self.items = items
        self.durations = durations
        self.files = files
        self.activeVersions = activeVersions
    }

    public mutating func count(_ item: SideItem, book: SearchBook) -> Int {
        var query = LibraryQuery()
        switch item {
        case .all: break
        case .favorites: query.favoritesOnly = true
        case .inbox(let filter): query.inbox = filter
        case .missing: query.missingSource = true
        case .kind(let type): query.type = type
        case .usage(let usage): query.usage = usage
        case .mark(let mark): query.takeMark = mark
        case .work(let filter): query.workFilter = filter
        case .companion(let filter): query.toggleCompanionFilter(filter)
        case .saved(let id):
            guard let saved = book.entry(id), saved.library == items.first?.library else { return 0 }
            query = saved.query
        case .library, .kinds, .searches, .companions: return 0
        }
        query.sort = nil
        // 「最近使用」は現在時刻に依存する。
        if !query.timeDependent, let cached = totals[item], cached.query == query { return cached.count }
        let count = query.results(in: items, durations: durations, files: files, activeVersions: activeVersions).count
        totals[item] = (query, count)
        return count
    }
}
