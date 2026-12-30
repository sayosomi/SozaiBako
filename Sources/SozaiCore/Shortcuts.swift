import Foundation

public struct KeyModifiers: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = Self(rawValue: 1)
    public static let option = Self(rawValue: 2)
    public static let control = Self(rawValue: 4)
    public static let shift = Self(rawValue: 8)

    public var label: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") +
        (contains(.shift) ? "⇧" : "") + (contains(.command) ? "⌘" : "")
    }
}

public enum MaterialDetail: Equatable, Sendable {
    case edit(AssetField)
    case license
    case works
    case repeatTags, undoEdit
}

public enum KeyAction: String, Codable, CaseIterable, Sendable {
    case openWork = "作品を開く"
    case reject = "撮影映像のNG"
    case conditions = "検索条件"
    case call = "呼び出し・非表示", search = "検索", preview = "プレビュー・試聴"
    case mode = "通常・コンパクト", details = "詳細", favorite = "お気に入り", back = "戻る"
    case materialInfo = "素材情報を編集", materialSource = "配布元 URL", materialTags = "タグを編集"
    case materialNote = "素材のメモ", materialLicense = "素材の利用条件", materialWorks = "使用作品"
    case repeatTags = "直前のタグを追加", undoEdit = "素材情報の変更を取り消す"
    case left = "左へ", right = "右へ", up = "上へ", down = "下へ"
    case extendLeft = "左へ範囲選択", extendRight = "右へ範囲選択", extendUp = "上へ範囲選択", extendDown = "下へ範囲選択"

    public var label: String { self == .materialLicense ? "素材の投稿用情報" : rawValue }

    public var initial: KeyBinding {
        switch self {
        case .call: KeyBinding(.position(49), [.control, .option])
        case .openWork: KeyBinding(.position(36))
        case .reject: KeyBinding(.character("x"))
        case .conditions: KeyBinding(.character("s"), [.shift, .command])
        case .search: KeyBinding(.character("f"), .command)
        case .preview: KeyBinding(.position(49))
        case .mode: KeyBinding(.character("m"), [.command, .shift])
        case .details: KeyBinding(.character("i"), .command)
        case .materialInfo: KeyBinding(.character("e"))
        case .materialSource: KeyBinding(.character("u"))
        case .repeatTags: KeyBinding(.character("t"), .shift)
        case .undoEdit: KeyBinding(.character("z"), .command)
        case .materialTags: KeyBinding(.character("t"))
        case .materialNote: KeyBinding(.character("m"))
        case .materialLicense: KeyBinding(.character("l"))
        case .materialWorks: KeyBinding(.character("w"))
        case .favorite: KeyBinding(.character("s"))
        case .back: KeyBinding(.position(53))
        case .left, .extendLeft: KeyBinding(.position(123), self == .left ? [] : .shift)
        case .right, .extendRight: KeyBinding(.position(124), self == .right ? [] : .shift)
        case .up, .extendUp: KeyBinding(.position(126), self == .up ? [] : .shift)
        case .down, .extendDown: KeyBinding(.position(125), self == .down ? [] : .shift)
        }
    }

    public static let materialActions: [KeyAction] = [
        .materialInfo, .materialSource, .materialTags, .materialNote, .materialLicense, .materialWorks,
        .repeatTags, .undoEdit
    ]

    public func materialDetail(in library: Library, count: Int) -> MaterialDetail? {
        if library == .footage {
            if self == .undoEdit { return .undoEdit }
            guard count > 0 else { return nil }
            switch self {
            case .materialInfo: return .edit(.title)
            case .materialLicense: return .license
            default: return nil
            }
        }
        guard library == .materials else { return nil }
        if self == .undoEdit { return .undoEdit }
        guard count > 0 else { return nil }
        switch self {
        case .repeatTags: return .repeatTags
        case .materialInfo: return .edit(.title)
        case .materialLicense: return .license
        case .materialSource where count == 1: return .edit(.source)
        case .materialTags: return .edit(.tags)
        case .materialNote where count == 1: return .edit(.note)
        case .materialWorks where count == 1: return .works
        default: return nil
        }
    }

    public var extendsSelection: Bool { [.extendLeft, .extendRight, .extendUp, .extendDown].contains(self) }

    public func delta(columns: Int) -> Int? {
        switch self {
        case .left, .extendLeft: -1
        case .right, .extendRight: 1
        case .up, .extendUp: -max(1, columns)
        case .down, .extendDown: max(1, columns)
        default: nil
        }
    }
}

public enum KeyMatch: Hashable, Codable, Sendable {
    case character(String)
    case position(UInt16)
}

public struct KeyBinding: Hashable, Codable, Sendable {
    public let match: KeyMatch
    public let modifiers: KeyModifiers
    public init(_ match: KeyMatch, _ modifiers: KeyModifiers = []) {
        self.match = match
        self.modifiers = modifiers
    }
}

public struct KeyboardLayout: Sendable {
    public let characters: [UInt16: String]
    private let locations: [String: UInt16]
    public init(_ characters: [UInt16: String]) {
        self.characters = characters
        locations = Dictionary(characters.map { ($1, $0) }, uniquingKeysWith: min)
    }

    public func code(_ match: KeyMatch) -> UInt16? {
        switch match {
        case .position(let value): value
        case .character(let letter): locations[letter]
        }
    }

    public func name(_ binding: KeyBinding) -> String {
        let key: String
        switch binding.match {
        case .character(let letter): key = letter.uppercased()
        case .position(let code):
            let labels: [UInt16: String] = [36: "Return", 48: "Tab", 49: "Space", 51: "⌫", 53: "Esc",
                                             123: "←", 124: "→", 125: "↓", 126: "↑"]
            key = labels[code] ?? characters[code]?.uppercased() ?? "Key \(code)"
        }
        return binding.modifiers.label + key
    }
}

public struct Shortcuts: Codable, Equatable, Sendable {
    public var bindings = Dictionary(uniqueKeysWithValues: KeyAction.allCases.map { ($0, $0.initial) })
    private var revision: Int? = 6
    public init() {}

    public mutating func upgrade(layout: KeyboardLayout) {
        let old = revision ?? 1
        let added: [(Int, KeyAction)] = [
            (2, .conditions), (3, .reject), (4, .openWork)
        ] + KeyAction.materialActions.map { ([.repeatTags, .undoEdit].contains($0) ? 6 : 5, $0) }
        for (version, action) in added where old < version && bindings[action] == nil {
            let initial = action.initial
            if let code = layout.code(initial.match),
               matching(code: code, modifiers: initial.modifiers, layout: layout).isEmpty {
                bindings[action] = initial
            }
        }
        revision = max(old, 6)
    }

    public func matching(code: UInt16, modifiers: KeyModifiers, layout: KeyboardLayout) -> [KeyAction] {
        KeyAction.allCases.filter { action in
            guard let binding = bindings[action], binding.modifiers == modifiers else { return false }
            return layout.code(binding.match) == code
        }
    }

    public func conflict(_ action: KeyAction, layout: KeyboardLayout) -> String? {
        guard let binding = bindings[action] else { return nil }
        guard let code = layout.code(binding.match) else { return "現在の配列にありません" }
        if action == .call && binding.modifiers.intersection([.command, .option, .control]).isEmpty {
            return "⌘、⌥、⌃のどれかが必要です"
        }
        let others = matching(code: code, modifiers: binding.modifiers, layout: layout).filter { $0 != action }
        if !others.isEmpty { return others.map(\.rawValue).joined(separator: "・") + " と重複" }
        return nil
    }

    public func localAction(code: UInt16, modifiers: KeyModifiers, layout: KeyboardLayout,
                            editing: Bool, composing: Bool) -> KeyAction? {
        guard !composing else { return nil }
        let found = matching(code: code, modifiers: modifiers, layout: layout)
        guard found.count == 1, let action = found.first, action != .call else { return nil }
        if editing {
            if action == .back && code == 53 { return action }
            if ![.search, .conditions].contains(action) || !modifiers.contains(.command) { return nil }
        }
        return action
    }
}
