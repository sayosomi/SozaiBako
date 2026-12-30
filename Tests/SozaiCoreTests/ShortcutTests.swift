import Foundation
import SozaiCore
import Testing

private let qwerty = KeyboardLayout([0: "a", 12: "q", 3: "f", 1: "s", 34: "i", 46: "m"])
private let azerty = KeyboardLayout([0: "q", 12: "a", 3: "f", 1: "s", 34: "i", 41: "m"])

@Test("文字は配列に合わせて移動し、位置は同じキーに残る。競合時は両方とも実行しない")
func layoutChanges() {
    var keys = Shortcuts()
    keys.bindings[.search] = KeyBinding(.character("a"), .command)
    keys.bindings[.mode] = KeyBinding(.position(12), .command)
    #expect(keys.conflict(.search, layout: qwerty) == nil)
    #expect(keys.localAction(code: 0, modifiers: .command, layout: qwerty, editing: false, composing: false) == .search)
    #expect(keys.localAction(code: 12, modifiers: .command, layout: qwerty, editing: false, composing: false) == .mode)
    #expect(keys.conflict(.search, layout: azerty)?.contains(KeyAction.mode.rawValue) == true)
    #expect(keys.localAction(code: 12, modifiers: .command, layout: azerty, editing: false, composing: false) == nil)
    keys.bindings[.mode] = nil
    #expect(keys.localAction(code: 12, modifiers: .command, layout: azerty, editing: false, composing: false) == .search)
    #expect(keys.localAction(code: 0, modifiers: .command, layout: azerty, editing: false, composing: false) == nil)
}

@Test("変換中や入力欄のSpace、Esc、移動キーを横取りしない")
func textEntry() {
    let config = Shortcuts()
    for key: UInt16 in [49, 53, 123, 1] {
        #expect(config.localAction(code: key, modifiers: [], layout: qwerty, editing: true, composing: true) == nil)
    }
    #expect(config.localAction(code: 49, modifiers: [], layout: qwerty, editing: true, composing: false) == nil)
    #expect(config.localAction(code: 49, modifiers: [], layout: qwerty, editing: false, composing: false) == .preview)
    #expect(config.localAction(code: 126, modifiers: .shift, layout: qwerty, editing: false, composing: false) == .extendUp)
    #expect(KeyAction.extendUp.delta(columns: 3) == -3)
    #expect(KeyAction.right.delta(columns: 3) == 1)
}

@Test("解除・変更・初期値を保存でき、呼び出しとの重複や修飾なしの登録を検出する")
func saveShortcuts() throws {
    var keys = Shortcuts()
    keys.bindings[.preview] = keys.bindings[.call]
    #expect(keys.conflict(.call, layout: qwerty) != nil)
    keys.bindings[.preview] = nil
    #expect(keys.conflict(.call, layout: qwerty) == nil)
    keys.bindings[.call] = KeyBinding(.position(0))
    #expect(keys.conflict(.call, layout: qwerty) != nil)
    keys.bindings[.call] = KeyBinding(.character("a"), [.control, .command])
    let data = try JSONEncoder().encode(keys)
    var restored = try JSONDecoder().decode(Shortcuts.self, from: data)
    #expect(restored == keys)
    let call = try #require(restored.bindings[.call])
    #expect(qwerty.name(call) == "⌃⌘A")
    #expect(azerty.code(call.match) == 12)
    restored.bindings[.call] = KeyAction.call.initial
    restored.bindings[.preview] = KeyAction.preview.initial
    #expect(restored == Shortcuts())
}

private let detailKeys: [(UInt16, String, KeyAction, MaterialDetail)] = [
    (14, "e", .materialInfo, .edit(.title)),
    (32, "u", .materialSource, .edit(.source)),
    (17, "t", .materialTags, .edit(.tags)),
    (46, "m", .materialNote, .edit(.note)),
    (37, "l", .materialLicense, .license),
    (13, "w", .materialWorks, .works)
]
private let detailLayout = KeyboardLayout(Dictionary(uniqueKeysWithValues: detailKeys.map { ($0.0, $0.1) }))

@Test("一覧から選んだ素材だけに詳細の基本6操作を送る。複数選択に応じて操作を絞る")
func materialDetailKeys() {
    let config = Shortcuts()
    #expect(Set(KeyAction.materialActions) == Set(detailKeys.map { $0.2 } + [.repeatTags, .undoEdit]))
    for (code, letter, action, detail) in detailKeys {
        #expect(config.bindings[action] == KeyBinding(.character(letter)))
        #expect(config.localAction(code: code, modifiers: [], layout: detailLayout,
                                   editing: false, composing: false) == action)
        #expect(action.materialDetail(in: .materials, count: 1) == detail)
        #expect(action.materialDetail(in: .materials, count: 0) == nil)
        let bulk: MaterialDetail? = [.materialInfo, .materialLicense, .materialTags].contains(action) ? detail : nil
        #expect(action.materialDetail(in: .materials, count: 2) == bulk)
        let shoot: MaterialDetail? = [.materialInfo, .materialLicense].contains(action) ? detail : nil
        for count in [1, 2] {
            #expect(action.materialDetail(in: .footage, count: count) == shoot)
            #expect(action.materialDetail(in: .works, count: count) == nil)
        }
        #expect(action.materialDetail(in: .footage, count: 0) == nil)
        #expect(config.localAction(code: code, modifiers: [], layout: detailLayout,
                                   editing: true, composing: false) == nil)
        #expect(config.localAction(code: code, modifiers: [], layout: detailLayout,
                                   editing: false, composing: true) == nil)
    }
    #expect(config.localAction(code: 46, modifiers: [.command, .shift], layout: detailLayout,
                               editing: false, composing: false) == .mode)
    #expect(KeyAction.details.materialDetail(in: .materials, count: 1) == nil)
}

@Test("旧設定の文字・位置・解除を保ち、空いている詳細キーだけを補う。再起動で解除を戻さない")
func upgradeDetailKeys() throws {
    var previous = Shortcuts()
    for (_, _, action, _) in detailKeys { previous.bindings[action] = nil }
    previous.bindings[.favorite] = KeyBinding(.character("e"))
    previous.bindings[.preview] = KeyBinding(.position(32))
    previous.bindings[.search] = nil
    let data = try JSONEncoder().encode(previous)
    var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    json["revision"] = 4
    var upgraded = try JSONDecoder().decode(Shortcuts.self, from: JSONSerialization.data(withJSONObject: json))
    upgraded.upgrade(layout: detailLayout)
    for (action, key) in previous.bindings { #expect(upgraded.bindings[action] == key) }
    #expect(upgraded.bindings[.search] == nil)
    #expect(upgraded.bindings[.materialInfo] == nil)
    #expect(upgraded.bindings[.materialSource] == nil)
    for (_, _, action, _) in detailKeys.dropFirst(2) { #expect(upgraded.bindings[action] == action.initial) }

    upgraded.bindings[.materialTags] = nil
    upgraded.bindings[.materialNote] = KeyBinding(.position(46))
    upgraded.bindings[.favorite] = nil
    var reopened = try JSONDecoder().decode(Shortcuts.self, from: JSONEncoder().encode(upgraded))
    reopened.upgrade(layout: detailLayout)
    #expect(reopened == upgraded)
    let switched = KeyboardLayout([46: "w", 13: "m"])
    #expect(reopened.conflict(.materialNote, layout: switched)?.contains(KeyAction.materialWorks.rawValue) == true)
    #expect(reopened.localAction(code: 46, modifiers: [], layout: switched,
                                editing: false, composing: false) == nil)
}
