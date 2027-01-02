import Foundation

/// 持ち運ぶのは条件とタグのみ。保存版やルール ID は外部から受け取らない。
public enum FilenameTagImport {
    public static let example = #"{"pattern":"^音声_([^_]+)_\\d+\\.wav$","tags":["音声","$1"]}"#

    public static let prompt = #"""
    SozaiBako の自動タグ付けルールを作ってください。回答は JSON オブジェクト1件、またはその配列だけにしてください。
    例（音声_Sweet_01.wav → 音声、Sweet）
    \#(example)
    必須は pattern（拡張子込みのファイル名に対する正規表現、UTF-8で256バイトまで）と tags（文字列配列、最大16タグ）。任意は regex（既定true、falseなら部分一致）、caseSensitive（既定false）、enabled（既定true）だけです。
    正規表現は ^ $ . [a-z] [^_] () (?:) | * + ? {n,m}（回数32まで）\d \w \s が使えます。先読み、後読み、後方参照、名前付きグループ、最短一致、インラインフラグは使えません。JSONではバックスラッシュを二重にします。
    できるだけ1ルールで、タグに固定文字列と括弧の参照 $1、$2 などを使ってください。参照は元の表記を保ちます。文字の $ は $$ と書きます。タグ内にカンマ・読点・改行は使えません。
    この後にファイル名の例と付けたいタグを書きます。
    """#

    public enum Failure: LocalizedError, Equatable {
        case format, tooLarge, capacity, rule(Int, String)
        public var errorDescription: String? {
            switch self {
            case .format: "ルールの JSON を1件または配列で貼り付けてください。引用符や \\\\ の数を確認してください。"
            case .tooLarge: "JSON は64 KiBまでです。分けて取り込んでください。"
            case .capacity: "現在の下書きと合わせて32ルールまでです。"
            case .rule(let index, let reason): "\(index)件目：\(reason)"
            }
        }
    }

    public static func parse(_ text: String, existingCount: Int) throws -> [FilenameTagRule] {
        guard text.utf8.count <= 65_536 else { throw Failure.tooLarge }
        var json = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if json.hasPrefix("```") {
            let lines = json.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            guard lines.count >= 3, ["```", "```json"].contains(lines[0].lowercased()), lines.last == "```" else {
                throw Failure.format
            }
            json = lines.dropFirst().dropLast().joined(separator: "\n")
        }
        guard let root = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { throw Failure.format }
        let objects = root as? [Any] ?? [root]
        guard !objects.isEmpty else { throw Failure.format }
        guard existingCount >= 0, existingCount <= 32, objects.count <= 32 - existingCount else { throw Failure.capacity }
        return try objects.enumerated().map { index, object in
            let number = index + 1
            guard let fields = object as? [String: Any], let pattern = fields["pattern"] as? String,
                  let tags = fields["tags"] as? [String] else {
                throw Failure.rule(number, "pattern は文字列、tags は文字列の配列で指定してください。")
            }
            let allowed = ["pattern", "tags", "regex", "caseSensitive", "enabled"]
            guard fields.keys.allSatisfy(allowed.contains) else {
                throw Failure.rule(number, "指定できる項目は \(allowed.joined(separator: ", ")) です。")
            }
            func flag(_ key: String, default fallback: Bool) throws -> Bool {
                guard let value = fields[key] else { return fallback }
                guard let bool = value as? NSNumber, CFGetTypeID(bool) == CFBooleanGetTypeID() else {
                    throw Failure.rule(number, "\(key) は true または false で指定してください。")
                }
                return bool.boolValue
            }
            let rule = try FilenameTagRule(enabled: flag("enabled", default: true), pattern: pattern,
                                           regex: flag("regex", default: true),
                                           caseSensitive: flag("caseSensitive", default: false), tags: tags)
            do { _ = try FilenameTagMatcher([rule]) }
            catch { throw Failure.rule(number, error.localizedDescription) }
            return rule
        }
    }
}
