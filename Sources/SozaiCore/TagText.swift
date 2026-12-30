import Foundation

/// 入力と旧台帳の形式は別。台帳の空白はタグの一部であり、書き換えない。
public enum TagText {
    private static let storedSeparators = CharacterSet(charactersIn: ",，、\n")

    public static func stored(_ text: String) -> [String] {
        text.components(separatedBy: storedSeparators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    public static func storage(_ tags: [String]) -> String {
        var seen = Set<String>()
        return tags.filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: ", ")
    }

    /// 引用符内の空白はタグの一部。旧台帳で区切りになる文字は引用しても入力不可。
    /// 書きかけの引用符を含む入力は確定せず、修正できるようにする。
    public static func input(_ text: String) -> [String]? {
        var tokens = [String](), token = "", quoted = false, escaped = false, closed = false
        func finish() {
            let value = token.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty && !tokens.contains(value) { tokens.append(value) }
            token = ""; closed = false
        }
        for char in text {
            if char.unicodeScalars.contains(where: { $0.value == 0 }) { return nil }
            let comma = ",，、".contains(char)
            if quoted {
                if char.unicodeScalars.contains(where: storedSeparators.contains) { return nil }
                if escaped {
                    guard char == "\"" || char == "\\" else { return nil }
                    token.append(char); escaped = false
                } else if char == "\\" { escaped = true }
                else if char == "\"" { quoted = false; closed = true }
                else { token.append(char) }
            } else if char.isWhitespace || comma {
                finish()
            } else if char == "\"" {
                guard token.isEmpty && !closed else { return nil }
                quoted = true
            } else {
                guard !closed else { return nil }
                token.append(char)
            }
        }
        guard !quoted && !escaped else { return nil }
        finish()
        return tokens
    }

    public static func display(_ tags: [String]) -> String {
        tags.map { tag in
            guard tag.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "\\" }) else { return tag }
            return "\"" + tag.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"") + "\""
        }.joined(separator: " ")
    }
}
