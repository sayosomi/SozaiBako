import Foundation

/// 範囲の起点とプレビュー対象を分け、表示順に選択を返す。
public struct AssetSelection: Sendable {
    private var ids = Set<Int64>()
    private var anchor: Int64?
    private var focus: Int64?
    private var cleared = false
    public private(set) var multiple = false

    public init() {}

    public func items(in visible: [Asset]) -> [Asset] {
        if cleared { return [] }
        let matches = ids.isEmpty ? [] : visible.filter { ids.contains($0.id) }
        if multiple { return matches }
        return matches.isEmpty ? Array(visible.prefix(1)) : matches
    }

    /// 現在表示している選択をそのまま引き継ぎ、複数選択中は0件を許す。
    public mutating func setMultiple(_ enabled: Bool, in visible: [Asset]) {
        guard multiple != enabled else { return }
        let current = items(in: visible)
        let focused = primary(in: current)?.id
        multiple = enabled
        if enabled {
            ids = Set(current.map(\.id))
            focus = focused
            anchor = anchor.flatMap { ids.contains($0) ? $0 : nil } ?? focused
            cleared = ids.isEmpty
        } else {
            // 通常に戻ったら一覧順の先頭1件。0件なら通常の初期選択に戻す。
            if let item = current.first ?? visible.first {
                select(item.id, in: visible)
            } else {
                ids = []
                focus = nil
                anchor = nil
                cleared = false
            }
        }
    }

    /// 検索で隠れた明示選択は捨てる。検索を解除しても勝手に選択に戻さない。
    @discardableResult
    public mutating func reconcile(in visible: [Asset]) -> Bool {
        guard multiple else { return false }
        let remaining = ids.intersection(visible.map(\.id))
        guard remaining != ids else { return false }
        ids = remaining
        cleared = ids.isEmpty
        let first = visible.first { ids.contains($0.id) }?.id
        if !(focus.map { ids.contains($0) } ?? false) { focus = first }
        if !(anchor.map { ids.contains($0) } ?? false) { anchor = focus }
        return true
    }

    /// 詳細の解除では古くなった行を新たに選択しない。
    public mutating func remove(_ id: Int64, in visible: [Asset]) {
        guard items(in: visible).contains(where: { $0.id == id }) else { return }
        select(id, in: visible, toggle: true)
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

    /// 通常クリックは選択を更新し、コンパクトの単独クリックの場合だけ現在の原本を再生対象にする。
    /// 修飾キーによる選択操作では、同じ表示行を押しても再生を始めない。
    public mutating func activate(_ id: Int64, in visible: [Asset], compact: Bool,
                                  extend: Bool = false, toggle: Bool = false,
                                  original: (Asset) -> URL) -> URL? {
        guard let item = visible.first(where: { $0.id == id }) else { return nil }
        select(id, in: visible, extend: extend, toggle: toggle || (multiple && !extend))
        guard compact, !multiple, !extend, !toggle else { return nil }
        let file = original(item)
        return [.audio, .video].contains(MediaType(file)) ? file : nil
    }

    /// 非表示の項目は渡さない。選択外の行を直接ドラッグしたときはその1件だけ。
    public func targets(from row: Asset?, in visible: [Asset]) -> [Asset] {
        let chosen = items(in: visible)
        if let row, !chosen.contains(where: { $0.id == row.id }) {
            return visible.first(where: { $0.id == row.id }).map { [$0] } ?? []
        }
        return chosen
    }

    /// 選択の表示行と、操作の対象素材を分ける。折りたたみグループの展開はここだけ。
    public func operationTargets(from row: Asset? = nil, in visible: [Asset],
                                 projection: MaterialGroupProjection? = nil, dragging: Bool = false) -> [Asset] {
        let rows = targets(from: row, in: visible)
        return projection?.targets(rows, dragging: dragging) ?? rows
    }

    /// 展開・折りたたみで別の素材へ選択を拡大しない。
    public mutating func removeRows(_ removed: Set<Int64>, in visible: [Asset]) {
        let remaining = items(in: visible).filter { !removed.contains($0.id) }
        selectGroup(remaining)
    }

    public func files(from row: Asset?, in visible: [Asset]) -> [URL] {
        targets(from: row, in: visible).map(\.file)
    }
}
