import Foundation

public enum MediaTime {
    /// 1 秒未満の効果音では再生位置と長さの単位をミリ秒で揃える。
    public static func label(_ seconds: Double, precisionFor duration: Double? = nil) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return "–:––" }
        if (duration ?? seconds) < 1, seconds < 2 {
            if seconds > 0 && seconds < 0.001 { return "<1 ms" }
            return "\(Int((seconds * 1000).rounded())) ms"
        }
        let total = Int(seconds)
        return "\(total / 60):" + String(format: "%02d", total % 60)
    }
}
