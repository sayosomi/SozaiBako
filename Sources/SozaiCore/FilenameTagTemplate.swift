import Foundation

/// タグを分割してから参照を解決する。ファイル名から取り出した値は再解釈しない。
struct FilenameTagTemplate: Sendable {
    private enum Part: Sendable {
        case literal(String), group(Int)
    }
    private let tags: [[Part]]
    let references: Set<Int>

    init(_ tags: [String]) throws {
        var groups = Set<Int>()
        self.tags = try tags.map { tag in
            var rest = tag[...], parts = [Part]()
            while let dollar = rest.firstIndex(of: "$") {
                if dollar != rest.startIndex { parts.append(.literal(String(rest[..<dollar]))) }
                rest = rest[rest.index(after: dollar)...]
                if rest.first == "$" {
                    parts.append(.literal("$"))
                    rest = rest.dropFirst()
                    continue
                }
                let digits = rest.prefix { $0.isASCII && $0.isNumber }
                guard digits.first != "0", let number = Int(digits) else { throw FilenameTagError.invalidCapture }
                groups.insert(number)
                parts.append(.group(number))
                rest = rest.dropFirst(digits.count)
            }
            if !rest.isEmpty { parts.append(.literal(String(rest))) }
            return parts
        }
        references = groups
    }

    func expand(_ captures: [Int: String], budget: inout Int) throws -> [String] {
        var result = [String]()
        var remaining = 1024
        tag: for parts in tags {
            var value = ""
            for part in parts {
                let piece: String
                switch part {
                case .literal(let text): piece = text
                case .group(let number):
                    guard let capture = captures[number] else { continue tag }
                    piece = capture
                }
                budget -= piece.utf8.count
                guard budget >= 0 else { throw FilenameTagError.complex }
                guard value.utf8.count + piece.utf8.count <= remaining else { continue tag }
                value += piece
            }
            // 区切りを含む値を複数タグに化けさせず、そのタグだけを見送る。
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let display = TagText.display([value])
            let size = display.utf8.count + (result.isEmpty ? 0 : 1)
            guard size <= remaining, TagText.input(display) == [value], TagText.stored(value) == [value],
                  !TagText.contains(result, equivalentTo: value) else { continue }
            result.append(value)
            remaining -= size
        }
        return result
    }
}
