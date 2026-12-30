import Foundation

/// Press は選択を確定せず、閾値に達した操作は以後クリックにならない。
/// AppKit のドラッグ成功・失敗・キャンセルいずれも同じ状態を使う。
public struct RowPointerGesture: Sendable {
    private var start: CGPoint?
    private let threshold: CGFloat

    public init(threshold: CGFloat = 3) {
        self.threshold = threshold
    }

    public mutating func press(at point: CGPoint, primary: Bool = true) {
        start = primary ? point : nil
    }

    private func moved(_ point: CGPoint, from origin: CGPoint) -> Bool {
        hypot(point.x - origin.x, point.y - origin.y) >= threshold
    }

    /// 一度だけドラッグを開始可能にする。URL を準備できなくてもクリックへ戻さない。
    public mutating func drag(to point: CGPoint) -> Bool {
        guard let start, moved(point, from: start) else { return false }
        cancel()
        return true
    }

    public mutating func release(at point: CGPoint, inside: Bool, primary: Bool = true) -> Bool {
        defer { cancel() }
        guard let start, inside, primary else { return false }
        return !moved(point, from: start)
    }

    public mutating func cancel() { start = nil }
}
