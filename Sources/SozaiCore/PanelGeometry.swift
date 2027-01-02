import Foundation

public enum PanelGeometry {
    public static func minimum(compact: Bool) -> CGSize {
        compact ? CGSize(width: 350, height: 470) : CGSize(width: 780, height: 450)
    }

    public static func frame(saved: CGRect?, compact: Bool, screen: CGRect) -> CGRect {
        let minSize = minimum(compact: compact)
        let initial = compact ? CGSize(width: 360, height: 660) : CGSize(width: 1080, height: 706)
        let size = saved?.size ?? initial
        let width = min(max(size.width, minSize.width), screen.width)
        let height = min(max(size.height, minSize.height), screen.height)
        let x = saved?.minX ?? (compact ? screen.maxX - width - 24 : screen.midX - width / 2)
        let y = saved?.minY ?? (compact ? screen.maxY - height - 50 : screen.midY - height / 2)
        return CGRect(x: min(max(x, screen.minX), screen.maxX - width),
                      y: min(max(y, screen.minY), screen.maxY - height), width: width, height: height)
    }
}

public struct CallKeyGate {
    private var down = false
    public init() {}

    public mutating func accepts(pressed: Bool, composing: Bool) -> Bool {
        defer { down = pressed }
        return pressed && !down && !composing
    }
}

/// 中央の一覧を残し、ウィンドウ縮小時には保存値を変えずに表示幅だけを制限する。
public struct PaneWidths {
    public let left, right: CGFloat
    public let leftRange, rightRange: ClosedRange<CGFloat>

    public init(total: CGFloat, left: CGFloat, right: CGFloat, rightVisible: Bool, searching: Bool) {
        let minimumLeft: CGFloat = 158
        let minimumRight: CGFloat = rightVisible ? (searching ? 284 : 228) : 0
        let space = max(minimumLeft + minimumRight, total - 274 - (rightVisible ? 18 : 9))
        self.left = min(max(minimumLeft, left), space - minimumRight)
        self.right = rightVisible ? min(max(minimumRight, right), space - self.left) : 0
        leftRange = minimumLeft...max(minimumLeft, space - self.right)
        rightRange = minimumRight...max(minimumRight, space - self.left)
    }
}
