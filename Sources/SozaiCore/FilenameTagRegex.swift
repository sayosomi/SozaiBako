import Foundation

/// 曖昧な構文は拒否する。バックトラックせず、有限状態集合を文字ごとに進める。
/// 一致位置・キャプチャは使わないため、先読み、後方参照などは対象外。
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
        case character([Atom], Bool), start, end
        case sequence([Expression]), alternative([Expression]), repeatOf(Expression, Int, Int?)
    }

    private struct Parser {
        var chars: [Character]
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
                if consume("?") {
                    guard consume(":") else { throw FilenameTagError.unsupported }
                }
                let child = try parse(depth: depth + 1)
                guard consume(")") else { throw FilenameTagError.syntax }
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
        case match, split(Int, Int), character([Atom], Bool, Int), start(Int), end(Int)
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
    init(_ pattern: String, sensitive: Bool) throws {
        var parser = Parser(chars: Array(pattern))
        let expression = try parser.parse()
        guard parser.current == nil else { throw FilenameTagError.syntax }
        var compiler = Compiler()
        entry = try compiler.compile(expression, then: 0)
        states = compiler.states
        self.sensitive = sensitive
    }

    func matches(_ filename: String, budget: inout Int) throws -> Bool {
        let chars = Array(filename)
        var pending = [Int]()
        for position in 0...chars.count {
            // 各位置で部分一致の始点も加える。同一状態は一回だけ評価する。
            pending.append(entry)
            var visited = Set<Int>(), following = [Int]()
            while let id = pending.popLast() {
                guard visited.insert(id).inserted else { continue }
                budget -= 1
                guard budget >= 0 else { throw FilenameTagError.complex }
                switch states[id] {
                case .match: return true
                case .split(let a, let b): pending.append(a); pending.append(b)
                case .start(let next): if position == 0 { pending.append(next) }
                case .end(let next): if position == chars.count { pending.append(next) }
                case .character(let atoms, let negate, let next):
                    if position < chars.count {
                        budget -= atoms.count
                        guard budget >= 0 else { throw FilenameTagError.complex }
                        if atoms.contains(where: { $0.matches(chars[position], sensitive: sensitive) }) != negate {
                            following.append(next)
                        }
                    }
                }
            }
            pending = following
        }
        return false
    }
}
