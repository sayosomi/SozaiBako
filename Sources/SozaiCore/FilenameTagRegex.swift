import Foundation

/// 曖昧な構文は拒否する。バックトラックせず、有限状態集合を文字ごとに進める。
/// タグが使うグループだけ位置を記録する。先読み、パターン内の後方参照などは対象外。
struct FilenameTagRegex: Sendable {
    enum Atom: Sendable {
        case literal(Character), range(Character, Character), digit, word, space, any
        func matches(_ value: Character, sensitive: Bool) -> Bool {
            switch self {
            case .literal(let char):
                return sensitive ? char == value : String(char).compare(String(value), options: .caseInsensitive) == .orderedSame
            case .range(let low, let high):
                func scalar(_ text: String) -> UInt32? {
                    text.unicodeScalars.count == 1 ? text.unicodeScalars.first?.value : nil
                }
                guard let a = scalar(String(low)), let b = scalar(String(high)) else { return false }
                let original = String(value)
                let candidates = sensitive ? [original] : [original, original.lowercased(), original.uppercased()]
                return candidates.compactMap(scalar).contains { a <= $0 && $0 <= b }
            case .digit:
                return value.unicodeScalars.count == 1 &&
                    value.unicodeScalars.first.map(CharacterSet.decimalDigits.contains) == true
            case .word: return value.isLetter || value.isNumber || value == "_"
            case .space: return value.isWhitespace
            case .any: return !value.isNewline
            }
        }
    }

    indirect enum Expression: Sendable {
        case character([Atom], Bool), start, end, capture(Int, Expression)
        case sequence([Expression]), alternative([Expression]), repeatOf(Expression, Int, Int?)
    }

    private struct Parser {
        let chars: [Character]
        let references: Set<Int>
        var groupCount = 0
        var index = 0
        var current: Character? { index < chars.count ? chars[index] : nil }
        mutating func take() -> Character? { defer { index += 1 }; return current }
        mutating func consume(_ char: Character) -> Bool {
            guard current == char else { return false }
            index += 1; return true
        }
        mutating func parse(depth: Int = 0) throws -> Expression {
            guard depth <= 12 else { throw FilenameTagError.complex }
            var alternatives = [Expression]()
            repeat {
                var sequence = [Expression]()
                while let char = current, char != "|" && char != ")" {
                    var item = try primary(depth: depth)
                    let limits: (Int, Int?)?
                    switch current {
                    case "*": index += 1; limits = (0, nil)
                    case "+": index += 1; limits = (1, nil)
                    case "?": index += 1; limits = (0, 1)
                    case "{":
                        index += 1
                        let min = try number()
                        let max: Int?
                        if consume(",") { max = current == "}" ? nil : try number() }
                        else { max = min }
                        guard consume("}"), max.map({ $0 >= min }) ?? true else { throw FilenameTagError.syntax }
                        limits = (min, max)
                    default: limits = nil
                    }
                    if let (min, max) = limits {
                        if case .start = item { throw FilenameTagError.syntax }
                        if case .end = item { throw FilenameTagError.syntax }
                        item = .repeatOf(item, min, max)
                    }
                    sequence.append(item)
                }
                guard !sequence.isEmpty else { throw FilenameTagError.syntax }
                alternatives.append(.sequence(sequence))
            } while consume("|")
            return .alternative(alternatives)
        }
        mutating func number() throws -> Int {
            var value = 0, found = false
            while let char = current, let digit = char.wholeNumberValue, char.isASCII {
                found = true; index += 1; value = value * 10 + digit
                guard value <= 32 else { throw FilenameTagError.complex }
            }
            guard found else { throw FilenameTagError.syntax }
            return value
        }
        mutating func escaped() throws -> Atom {
            guard let char = take() else { throw FilenameTagError.syntax }
            switch char {
            case "d": return .digit
            case "w": return .word
            case "s": return .space
            case "n": return .literal("\n")
            case "r": return .literal("\r")
            case "t": return .literal("\t")
            default:
                guard "\\.^$|?*+()[]{}-".contains(char) else { throw FilenameTagError.unsupported }
                return .literal(char)
            }
        }
        mutating func classAtom() throws -> Atom {
            guard let char = take(), char != "]" else { throw FilenameTagError.syntax }
            return char == "\\" ? try escaped() : .literal(char)
        }
        mutating func primary(depth: Int) throws -> Expression {
            guard let char = take() else { throw FilenameTagError.syntax }
            switch char {
            case "^": return .start
            case "$": return .end
            case ".": return .character([.any], false)
            case "(":
                let group: Int?
                if consume("?") {
                    guard consume(":") else { throw FilenameTagError.unsupported }
                    group = nil
                } else {
                    groupCount += 1
                    group = groupCount
                }
                let child = try parse(depth: depth + 1)
                guard consume(")") else { throw FilenameTagError.syntax }
                if let group, references.contains(group) { return .capture(group, child) }
                return child
            case "[":
                let negate = consume("^")
                var atoms = [Atom]()
                while let c = current, c != "]" {
                    let a = try classAtom()
                    if current == "-", index + 1 < chars.count, chars[index + 1] != "]" {
                        index += 1
                        let b = try classAtom()
                        guard case .literal(let lo) = a, case .literal(let hi) = b,
                              lo.unicodeScalars.count == 1, hi.unicodeScalars.count == 1,
                              lo.unicodeScalars.first!.value <= hi.unicodeScalars.first!.value
                        else { throw FilenameTagError.syntax }
                        atoms.append(.range(lo, hi))
                    } else { atoms.append(a) }
                }
                guard consume("]"), !atoms.isEmpty else { throw FilenameTagError.syntax }
                return .character(atoms, negate)
            case "\\": return .character([try escaped()], false)
            case "*", "+", "?", "{", "}", "]": throw FilenameTagError.syntax
            default: return .character([.literal(char)], false)
            }
        }
    }

    private enum State: Sendable {
        case match, split(Int, Int), save(Int, Int), character([Atom], Bool, Int), start(Int), end(Int)
    }
    private struct Compiler {
        var states: [State] = [.match]
        var work = 0
        mutating func add(_ state: State) throws -> Int {
            guard states.count < 256 else { throw FilenameTagError.complex }
            states.append(state); return states.count - 1
        }
        mutating func compile(_ expression: Expression, then next: Int) throws -> Int {
            // {0} など状態を増やさない入れ子でも展開回数自体を制限する。
            work += 1
            guard work <= 2048 else { throw FilenameTagError.complex }
            switch expression {
            case .character(let atoms, let negate): return try add(.character(atoms, negate, next))
            case .start: return try add(.start(next))
            case .end: return try add(.end(next))
            case .capture(let group, let child):
                let end = try add(.save(2 * group + 1, next))
                let start = try compile(child, then: end)
                return try add(.save(2 * group, start))
            case .sequence(let children):
                var result = next
                for child in children.reversed() { result = try compile(child, then: result) }
                return result
            case .alternative(let children):
                var result: Int?
                for child in children.reversed() {
                    let entry = try compile(child, then: next)
                    if let prior = result { result = try add(.split(entry, prior)) } else { result = entry }
                }
                return result ?? next
            case .repeatOf(let child, let minimum, let maximum):
                var result = next
                if let maximum {
                    for _ in minimum..<maximum {
                        let entry = try compile(child, then: result)
                        result = try add(.split(entry, result))
                    }
                } else {
                    let loop = try add(.split(next, next))
                    let entry = try compile(child, then: loop)
                    states[loop] = .split(entry, next)
                    result = loop
                }
                for _ in 0..<minimum { result = try compile(child, then: result) }
                return result
            }
        }
    }

    private let entry: Int
    private let states: [State]
    let sensitive: Bool
    private let references: Set<Int>
    init(_ pattern: String, sensitive: Bool, references: Set<Int>) throws {
        self.references = references
        var parser = Parser(chars: Array(pattern), references: references)
        let expression = try parser.parse()
        guard parser.current == nil else { throw FilenameTagError.syntax }
        guard references.allSatisfy({ $0 > 0 && $0 <= parser.groupCount }) else { throw FilenameTagError.invalidCapture }
        var compiler = Compiler()
        entry = try compiler.compile(expression, then: 0)
        states = compiler.states
        self.sensitive = sensitive
    }

    /// 開始位置、選択肢の記述順、繰り返しの継続を優先。同じ位置・状態の後続経路は
    /// 結果の可否が同じなので、優先経路のキャプチャだけを残す。
    func match(_ filename: String, budget: inout Int) throws -> [Int: String]? {
        let chars = Array(filename)
        typealias Thread = (id: Int, offsets: [Int])
        let initial = [Int](repeating: -1, count: references.max().map { 2 * $0 + 2 } ?? 0)
        var following = [Thread]()
        var best: [Int]?
        for position in 0...chars.count {
            var pending = [Thread]()
            if best == nil { pending.append((entry, initial)) }
            pending.append(contentsOf: following.reversed())
            following.removeAll(keepingCapacity: true)
            var visited = Set<Int>()
            while let (id, offsets) = pending.popLast() {
                guard visited.insert(id).inserted else { continue }
                budget -= 1
                guard budget >= 0 else { throw FilenameTagError.complex }
                switch states[id] {
                case .match:
                    if references.isEmpty { return [:] }
                    // 既に次の文字へ進んだ、より優先度が高い経路だけを続ける。
                    best = offsets
                    pending.removeAll()
                case .split(let a, let b):
                    pending.append((b, offsets))
                    pending.append((a, offsets))
                case .save(let slot, let next):
                    budget -= offsets.count
                    guard budget >= 0 else { throw FilenameTagError.complex }
                    var saved = offsets
                    saved[slot] = position
                    pending.append((next, saved))
                case .start(let next): if position == 0 { pending.append((next, offsets)) }
                case .end(let next): if position == chars.count { pending.append((next, offsets)) }
                case .character(let atoms, let negate, let next):
                    if position < chars.count {
                        budget -= atoms.count
                        guard budget >= 0 else { throw FilenameTagError.complex }
                        if atoms.contains(where: { $0.matches(chars[position], sensitive: sensitive) }) != negate {
                            following.append((next, offsets))
                        }
                    }
                }
            }
            if best != nil && following.isEmpty { break }
        }
        guard let best else { return nil }
        var captures = [Int: String]()
        for group in references {
            let start = best[2 * group], end = best[2 * group + 1]
            if start >= 0 && end > start { captures[group] = String(chars[start..<end]) }
        }
        return captures
    }
}
