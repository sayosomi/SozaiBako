import Foundation

public enum SideItem: Hashable, Codable, Sendable {
    case library, kinds, searches
    case saved(UUID)
    case all, favorites, missing, kind(MediaType)
    case mark(TakeMark), work(WorkFilter), usage(UsageFilter)

    public var parent: SideItem? {
        switch self {
        case .library, .kinds, .searches: nil
        case .saved: .searches
        case .all, .favorites, .missing, .mark, .work, .usage: .library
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
