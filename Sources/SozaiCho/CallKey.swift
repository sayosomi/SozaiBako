import AppKit
import Carbon.HIToolbox
import SozaiCore

@MainActor
final class CallKey {
    static let shared = CallKey()
    private var gate = CallKeyGate()
    private var token: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: (() -> Void)?

    func install(key: UInt32, modifiers: UInt32, action: @escaping () -> Void) -> Bool {
        uninstall()
        var types = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        let target = GetApplicationEventTarget()
        let installed = InstallEventHandler(target, { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == 0x535A484B, id.id == 1
            else { return OSStatus(eventNotHandledErr) }
            let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            MainActor.assumeIsolated { CallKey.shared.handle(pressed: down) }
            return noErr
        }, 2, &types, nil, &handler)
        guard installed == noErr else { return false }
        let status = RegisterEventHotKey(key, modifiers, EventHotKeyID(signature: 0x535A484B, id: 1),
                                         target, OptionBits(kEventHotKeyExclusive), &token)
        guard status == noErr else { uninstall(); return false }
        self.action = action
        return true
    }

    private func handle(pressed: Bool) {
        let editor = NSApp.keyWindow?.firstResponder as? NSTextView
        if gate.accepts(pressed: pressed, composing: NSApp.isActive && editor?.hasMarkedText() == true) {
            action?()
        }
    }

    func uninstall() {
        if let token { UnregisterEventHotKey(token) }
        if let handler { RemoveEventHandler(handler) }
        token = nil
        handler = nil
        action = nil
        gate = CallKeyGate()
    }
}
