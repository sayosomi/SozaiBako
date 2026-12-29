import AppKit
import Carbon.HIToolbox

let signature: OSType = 0x535A484B
let hotKey = EventHotKeyID(signature: signature, id: 1)
let pressed = UInt32(kEventHotKeyPressed)
let released = UInt32(kEventHotKeyReleased)

struct KeyGate {
    private var down = false

    mutating func shouldToggle(event: UInt32, composing: Bool) -> Bool {
        if event == released { down = false; return false }
        guard event == pressed, !down else { return false }
        down = true
        return !composing
    }
}

func register(_ ref: inout EventHotKeyRef?) -> OSStatus {
    RegisterEventHotKey(UInt32(kVK_Space), UInt32(controlKey | optionKey), hotKey,
                        GetApplicationEventTarget(), OptionBits(kEventHotKeyExclusive), &ref)
}

func test() {
    var gate = KeyGate()
    for _ in 0..<20 {
        precondition(gate.shouldToggle(event: pressed, composing: false))
        precondition(!gate.shouldToggle(event: pressed, composing: false))
        precondition(!gate.shouldToggle(event: released, composing: false))
    }
    precondition(!gate.shouldToggle(event: pressed, composing: true))
    precondition(!gate.shouldToggle(event: pressed, composing: false))
    precondition(!gate.shouldToggle(event: released, composing: true))
    precondition(gate.shouldToggle(event: pressed, composing: false))

    var first: EventHotKeyRef?
    var second: EventHotKeyRef?
    let status = register(&first)
    guard status == noErr, let active = first else {
        print("⌃⌥Space を登録できません。競合を確認してください（\(status)）")
        exit(1)
    }
    precondition(register(&second) != noErr && second == nil)
    precondition(UnregisterEventHotKey(active) == noErr)
    precondition(register(&second) == noErr)
    precondition(UnregisterEventHotKey(second!) == noErr)
    print("PASS  press/release, marked text, duplicate registration, unregister, re-register")
}

final class Controller: NSObject, NSApplicationDelegate {
    private let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 340, height: 218),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
    private let search = NSTextField()
    private let status = NSTextField(labelWithString: "")
    private var previous: NSRunningApplication?
    private var gate = KeyGate()
    private var token: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var count = 0

    func applicationDidFinishLaunching(_ note: Notification) {
        window.title = "素材帖　／　呼び出しのテスト"
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        let content = window.contentView!
        let title = NSTextField(labelWithString: "⌃ ⌥ Space   で呼び出し・非表示")
        title.font = .systemFont(ofSize: 18, weight: .semibold)
        title.frame = NSRect(x: 20, y: 165, width: 305, height: 28)
        content.addSubview(title)
        status.frame = NSRect(x: 20, y: 127, width: 306, height: 32)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.maximumNumberOfLines = 2
        content.addSubview(status)
        search.placeholderString = "日本語の変換を試す（保存なし）"
        search.frame = NSRect(x: 20, y: 83, width: 300, height: 33)
        search.font = .systemFont(ofSize: 16)
        search.bezelStyle = .roundedBezel
        content.addSubview(search)
        let quit = NSButton(title: "終了", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        quit.frame = NSRect(x: 15, y: 19, width: 95, height: 36)
        content.addSubview(quit)
        let hide = NSButton(title: "隠して戻る", target: self, action: #selector(dismiss))
        hide.frame = NSRect(x: 186, y: 19, width: 140, height: 36)
        content.addSubview(hide)

        var specs = [pressed, released].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: $0) }
        let installed = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let context, let event else { return OSStatus(eventNotHandledErr) }
            var key = EventHotKeyID()
            let result = GetEventParameter(event, EventParamName(kEventParamDirectObject),
                                           EventParamType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &key)
            guard result == noErr, key.signature == signature, key.id == hotKey.id
                else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<Controller>.fromOpaque(context).takeUnretainedValue()
            owner.handle(GetEventKind(event))
            return noErr
        }, 2, &specs, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let result = installed == noErr ? register(&token) : installed
        hide.isEnabled = result == noErr
        status.stringValue = result == noErr ? "登録済み　隠してから編集画面でお試しください" :
            "登録失敗（\(result)）　競合を確認して再起動してください"
        if let screen = window.screen {
            window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - 368,
                                                y: screen.visibleFrame.maxY - 90))
        }
        show()
    }

    private func show() {
        if let front = NSWorkspace.shared.frontmostApplication, front != .current {
            previous = front
        }
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(search)
    }

    @objc func dismiss() {
        let target = previous
        previous = nil
        NSApp.hide(nil)
        if let target, !target.isTerminated { target.activate(options: []) }
    }

    private func handle(_ kind: UInt32) {
        let composing = NSApp.isActive && (search.currentEditor() as? NSTextView)?.hasMarkedText() == true
        guard gate.shouldToggle(event: kind, composing: composing) else { return }
        if NSApp.isActive && window.isVisible { dismiss(); return }
        count += 1
        status.stringValue = "ホットキーで呼び出しました　\(count) 回"
        show()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { show() }
        return true
    }

    func applicationWillTerminate(_ note: Notification) {
        if let token { UnregisterEventHotKey(token) }
        if let handler { RemoveEventHandler(handler) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
if CommandLine.arguments.contains("--test") {
    test()
} else {
    let delegate = Controller()
    let menu = NSMenu()
    let entry = NSMenuItem()
    menu.addItem(entry)
    entry.submenu = NSMenu()
    entry.submenu?.addItem(withTitle: "テストを終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    app.mainMenu = menu
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
