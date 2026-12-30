import Foundation

struct SearchProblem: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

public struct SearchChip: Identifiable, Sendable {
    public let id: Int
    public let prefix: String
    public let label: String
    public var suffix = ""
}

indirect enum SearchNode: Sendable {
    case term(String, SearchPredicate)
    case not(SearchNode)
    case all([SearchNode])
    case any([SearchNode])

    var clauses: [Self] {
        if case .all(let terms) = self { return terms }
        return [self]
    }

    var rendered: String {
        switch self {
        case .term(let source, _): source
        case .not(let node): "-" + node.grouped
        case .all(let nodes): nodes.map(\.conjunct).joined(separator: " ")
        case .any(let nodes): nodes.map(\.rendered).joined(separator: " || ")
        }
    }

    private var grouped: String {
        switch self {
        case .all, .any: "(" + rendered + ")"
        default: rendered
        }
    }

    var conjunct: String {
        if case .any = self { return grouped }
        return rendered
    }

    func contains(_ test: (SearchPredicate) -> Bool) -> Bool {
        switch self {
        case .term(_, let predicate): test(predicate)
        case .not(let node): node.contains(test)
        case .any(let nodes), .all(let nodes): nodes.contains { $0.contains(test) }
        }
    }

    func matches(_ row: SearchRow) -> Bool {
        switch self {
        case .term(_, let predicate): predicate.matches(row)
        case .not(let node): !node.matches(row)
        case .all(let nodes): nodes.allSatisfy { $0.matches(row) }
        case .any(let nodes): nodes.contains { $0.matches(row) }
        }
    }

    func chips(into chips: inout [SearchChip], prefix: String = "") {
        switch self {
        case .term(let raw, _):
            chips.append(SearchChip(id: chips.count, prefix: prefix, label: raw))
        case .not(.term(let raw, _)):
            chips.append(SearchChip(id: chips.count, prefix: prefix, label: "-" + raw))
        case .not(let node):
            node.chips(into: &chips, prefix: prefix + "-(")
            chips[chips.count - 1].suffix += ")"
        case .all(let nodes), .any(let nodes):
            for (index, node) in nodes.enumerated() {
                let separator = index == 0 ? prefix : (isOr ? "||" : "")
                let group = !isOr && node.isOr
                node.chips(into: &chips, prefix: separator + (group ? "(" : ""))
                if group { chips[chips.count - 1].suffix += ")" }
            }
        }
    }

    private var isOr: Bool { if case .any = self { return true }; return false }

    // 同じ語が複数あってもクリックした葉だけを取り除く。空になった括弧や否定も残さない。
    func removing(_ target: Int, position: inout Int) -> Self? {
        switch self {
        case .term:
            defer { position += 1 }
            return position == target ? nil : self
        case .not(let child):
            return child.removing(target, position: &position).map(Self.not)
        case .all(let nodes), .any(let nodes):
            let remaining = nodes.compactMap { $0.removing(target, position: &position) }
            if remaining.count < 2 { return remaining.first }
            return isOr ? .any(remaining) : .all(remaining)
        }
    }
}

struct SearchParser {
    private var rest: Substring

    init(_ source: String) {
        rest = source[...]
    }

    private mutating func spaces() { rest = rest.drop(while: \.isWhitespace) }

    mutating func parse() throws -> SearchNode? {
        spaces()
        if rest.isEmpty { return nil }
        let result = try disjunction(depth: 0)
        guard rest.isEmpty else { throw SearchProblem("余分な ) があります") }
        return result
    }

    private mutating func disjunction(depth: Int) throws -> SearchNode {
        var nodes = [try conjunction(depth: depth)]
        while rest.hasPrefix("||") {
            rest.removeFirst(2)
            nodes.append(try conjunction(depth: depth))
        }
        return nodes.count == 1 ? nodes[0] : .any(nodes)
    }

    private mutating func conjunction(depth: Int) throws -> SearchNode {
        var nodes = [SearchNode]()
        repeat {
            if !nodes.isEmpty && rest.hasPrefix("&&") { rest.removeFirst(2) }
            let node = try operand(depth: depth)
            nodes.append(contentsOf: node.clauses)
            spaces()
        } while !rest.isEmpty && rest.first != ")" && !rest.hasPrefix("||")
        return nodes.count == 1 ? nodes[0] : .all(nodes)
    }

    private mutating func operand(depth: Int) throws -> SearchNode {
        guard depth < 64 else { throw SearchProblem("括弧や除外の入れ子が深すぎます") }
        spaces()
        if rest.first == "-" {
            rest.removeFirst()
            return .not(try operand(depth: depth + 1))
        }
        if rest.first == "(" {
            rest.removeFirst()
            let group = try disjunction(depth: depth + 1)
            guard rest.first == ")" else { throw SearchProblem("閉じ括弧 ) が必要です") }
            rest.removeFirst()
            return group
        }
        // 解像度の貼り付けは項目名や引用符のない数値の組だけ。チップでも一語として扱う。
        if rest.first?.isNumber == true,
           let match = rest.range(of: #"^\d+\s*[×xXｘＸ]\s*\d+(?=$|\s|[()]|&&|\|\|)"#, options: .regularExpression) {
            let raw = String(rest[match])
            let normal = raw.replacingOccurrences(of: #"\s*[×xXｘＸ]\s*"#, with: "x", options: .regularExpression)
            rest = rest[match.upperBound...]
            return .term(raw, .pastedSize(normal, raw.split(whereSeparator: \.isWhitespace).map(String.init)))
        }
        let start = rest.startIndex
        var quoted = false
        var value = ""
        var field: String?
        var exact = false
        while let ch = rest.first {
            if !quoted && (ch.isWhitespace || ch == "(" || ch == ")" || rest.hasPrefix("||") || rest.hasPrefix("&&")) { break }
            rest.removeFirst()
            if ch == "\"" {
                quoted.toggle()
            } else if quoted && ch == "\\" && (rest.first == "\"" || rest.first == "\\") {
                value.append(rest.removeFirst())
            } else if ch == ":", !quoted, field == nil, !value.isEmpty,
                      value.allSatisfy({ $0.isASCII && $0.isLetter }), !rest.hasPrefix("//") {
                field = value.lowercased()
                value = ""
                if rest.first == "=" { exact = true; rest.removeFirst() }
            } else { value.append(ch) }
        }
        guard !quoted else { throw SearchProblem("引用符 \" を閉じてください") }
        guard !value.isEmpty else { throw SearchProblem(field.map { "\($0): の値を入力してください" } ?? "検索する語を入力してください") }
        let raw = String(rest.base[start..<rest.startIndex])
        return .term(raw, try SearchPredicate(field, value: value, exact: exact))
    }

    static func literalWords(_ input: String) -> String {
        input.split(whereSeparator: \.isWhitespace).map { part in
            part.first == "-" || part.contains(where: { "():\"&|".contains($0) })
                ? quoted(String(part)) : String(part)
        }.joined(separator: " ")
    }

    static func quoted(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
