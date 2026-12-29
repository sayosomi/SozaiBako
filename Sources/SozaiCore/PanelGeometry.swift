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
