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
