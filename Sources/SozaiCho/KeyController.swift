import Carbon.HIToolbox
import Combine
import SozaiCore
import SwiftUI

private extension KeyModifiers {
    init(_ flags: NSEvent.ModifierFlags) {
        self = []
        if flags.contains(.command) { insert(.command) }
        if flags.contains(.shift) { insert(.shift) }
        if flags.contains(.option) { insert(.option) }
        if flags.contains(.control) { insert(.control) }
    }

    var carbon: UInt32 {
        var mask: UInt32 = 0
        if contains(.command) { mask |= UInt32(cmdKey) }
        if contains(.shift) { mask |= UInt32(shiftKey) }
        if contains(.control) { mask |= UInt32(controlKey) }
        if contains(.option) { mask |= UInt32(optionKey) }
        return mask
    }
}

extension KeyboardLayout {
    /// 修飾キーを外した文字と物理位置を、入力ソースの変更時に引き直す。
    static func current() -> Self {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData)
        else { return Self([:]) }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return Self([:]) }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var map: [UInt16: String] = [:]
        for code in 0...UInt16(127) {
            var dead: UInt32 = 0, length = 0
            var units = [UniChar](repeating: 0, count: 8)
            let result = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask),
                                        &dead, units.count, &length, &units)
            guard result == noErr, length > 0 else { continue }
            let value = String(decoding: units.prefix(length), as: UTF16.self).lowercased()
            guard value.count == 1, let first = value.unicodeScalars.first,
                  !CharacterSet.controlCharacters.contains(first), !CharacterSet.whitespaces.contains(first),
                  first.value < 0xF700 else { continue }
            map[code] = value
        }
        withExtendedLifetime(source) {}
        return Self(map)
    }
}

@MainActor
final class KeyController: NSObject, ObservableObject {
    @Published private(set) var config = Shortcuts()
    @Published private(set) var layout = KeyboardLayout.current()
    @Published private(set) var keyUnavailable = false
    @Published var editing = false
    @Published var disabledDetails = Set(KeyAction.materialActions)
    @Published var recording: KeyAction?
    @Published var message: String?
    let actions = PassthroughSubject<KeyAction, Never>()
    var showingImage = false
    private var monitor: Any?
    weak var detailView: NSView?
    private weak var window: NSWindow?
    private weak var panel: PanelController?
    private let store = "keyboard.bindings.v1"

    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey: store),
           var saved = try? JSONDecoder().decode(Shortcuts.self, from: data) {
            saved.upgrade(layout: layout)
            config = saved
        }
    }

    func attach(_ window: NSWindow, panel: PanelController) {
        guard self.window !== window else { return }
        self.window = window
        self.panel = panel
        NotificationCenter.default.addObserver(self, selector: #selector(close),
                                                name: NSWindow.willCloseNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(close),
                                                name: NSApplication.willTerminateNotification, object: nil)
        let notification = NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(refresh),
                                                             name: notification, object: nil,
                                                             suspensionBehavior: .deliverImmediately)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.consume(event) == true ? nil : event
        }
        refresh()
    }

    @objc private func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        CallKey.shared.uninstall()
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        window = nil
    }

    @objc private func refresh() {
        layout = .current()
        register()
    }

    private func register() {
        CallKey.shared.uninstall()
        keyUnavailable = false
        guard recording == nil, let binding = config.bindings[.call],
              config.conflict(.call, layout: layout) == nil, let code = layout.code(binding.match) else { return }
        keyUnavailable = !CallKey.shared.install(key: UInt32(code), modifiers: binding.modifiers.carbon) {
            [weak self] in self?.panel?.call()
        }
    }

    func issue(_ action: KeyAction) -> String? {
        if action == .call && keyUnavailable { return "ほかのアプリと競合しています" }
        return config.conflict(action, layout: layout)
    }

    var warning: String? {
        let blocked = KeyAction.allCases.filter { issue($0) != nil }
        return blocked.isEmpty ? nil : "キー設定を確認してください（" + blocked.map(\.rawValue).joined(separator: "・") + "）"
    }

    func listAction(_ event: NSEvent) -> KeyAction? {
        config.localAction(code: event.keyCode, modifiers: KeyModifiers(event.modifierFlags), layout: layout,
                           editing: false, composing: false)
    }

    func label(_ action: KeyAction) -> String {
        guard let binding = config.bindings[action], issue(action) == nil else { return "" }
        return layout.name(binding)
    }

    func help(_ text: String, _ action: KeyAction) -> String {
        let key = label(action)
        return key.isEmpty ? text : "\(text)（\(key)）"
    }

    func record(_ action: KeyAction?) {
        recording = action
        message = nil
        register()
    }

    func assign(_ action: KeyAction, _ value: KeyBinding?) {
        var changed = config
        changed.bindings[action] = value
        if let problem = changed.conflict(action, layout: layout) {
            message = action.rawValue + "　" + problem
            return
        }
        save(changed)
    }

    func reset() { save(Shortcuts()) }

    private func save(_ shortcuts: Shortcuts) {
        guard let data = try? JSONEncoder().encode(shortcuts) else { message = "保存できません"; return }
        UserDefaults.standard.set(data, forKey: store)
        config = shortcuts
        record(nil)
    }

    func usePosition(_ action: KeyAction, enabled: Bool) {
        guard let current = config.bindings[action], let code = layout.code(current.match) else { return }
        if enabled {
            assign(action, KeyBinding(.position(code), current.modifiers))
        } else if let letter = layout.characters[code], layout.code(.character(letter)) == code {
            assign(action, KeyBinding(.character(letter), current.modifiers))
        } else {
            message = "このキーは位置で指定します"
        }
    }

    private func consume(_ event: NSEvent) -> Bool {
        let code = event.keyCode, flags = KeyModifiers(event.modifierFlags)
        if editing {
            guard let action = recording else { return false }
            if event.isARepeat { return true }
            let key: KeyMatch
            if case .character = config.bindings[action]?.match, let letter = layout.characters[code],
               layout.code(.character(letter)) == code {
                key = .character(letter)
            } else {
                key = .position(code)
            }
            assign(action, KeyBinding(key, flags))
            return true
        }
        if showingImage {
            if config.localAction(code: code, modifiers: flags, layout: layout, editing: false, composing: false) == .back {
                actions.send(.back)
                return true
            }
            return false
        }
        guard let target = event.window, let window, window.attachedSheet == nil else { return false }
        let inDetails = target !== window && panel?.details == true && target === detailView?.window
        guard target === window || inDetails else { return false }
        let field = target.firstResponder as? NSTextView
        guard let action = config.localAction(code: code, modifiers: flags, layout: layout,
                                              editing: field?.isEditable == true,
                                              composing: field?.hasMarkedText() == true) else { return false }
        guard !disabledDetails.contains(action) else { return false }
        if inDetails && action != .back && action != .details && !KeyAction.materialActions.contains(action) {
            return false
        }
        if !event.isARepeat || action.delta(columns: 1) != nil { actions.send(action) }
        return true
    }
}
