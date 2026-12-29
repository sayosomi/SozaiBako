import Foundation

/// 範囲の起点とプレビュー対象を分け、表示順に選択を返す。
public struct AssetSelection: Sendable {
    private var ids = Set<Int64>()
    private var anchor: Int64?
    private var focus: Int64?
    private var cleared = false

    public init() {}

    public func items(in visible: [Asset]) -> [Asset] {
        if cleared { return [] }
        let matches = ids.isEmpty ? [] : visible.filter { ids.contains($0.id) }
        return matches.isEmpty ? Array(visible.prefix(1)) : matches
    }

    public func primary(in chosen: [Asset]) -> Asset? {
        chosen.first { $0.id == focus } ?? chosen.first
    }

    public mutating func selectGroup(_ entries: [Asset]) {
        ids = Set(entries.map(\.id))
        focus = entries.first?.id
        anchor = focus
        cleared = ids.isEmpty
    }

    public mutating func select(_ id: Int64, in visible: [Asset], extend: Bool = false, toggle: Bool = false) {
        guard let index = visible.firstIndex(where: { $0.id == id }) else { return }
        let prior = items(in: visible)
        let current = Set(prior.map(\.id))
        if extend, let first = anchor.flatMap({ current.contains($0) ? $0 : nil }) ?? primary(in: prior)?.id,
           let start = visible.firstIndex(where: { $0.id == first }) {
            ids = toggle ? current : []
            ids.formUnion(visible[min(start, index)...max(start, index)].map(\.id))
            anchor = first
            focus = id
        } else if toggle {
            ids = current
            if !ids.insert(id).inserted {
                ids.remove(id)
                focus = prior.first(where: { ids.contains($0.id) })?.id
            } else {
                focus = id
            }
            anchor = focus
        } else {
            ids = [id]
            anchor = id
            focus = id
        }
        cleared = ids.isEmpty
    }

    /// 非表示の項目は渡さない。選択外の行を直接ドラッグしたときはその1件だけ。
    public func files(from row: Asset?, in visible: [Asset]) -> [URL] {
        let chosen = items(in: visible)
        if let row, !chosen.contains(where: { $0.id == row.id }) {
            return visible.first(where: { $0.id == row.id }).map { [$0.file] } ?? []
        }
        return chosen.map(\.file)
    }
}
