import AppKit

// 同じ場所に置いた見本だけを渡す。アプリ終了後も元ファイルを残す。
let samples = Bundle.main.bundleURL.deletingLastPathComponent()
    .appendingPathComponent("Samples", isDirectory: true)
let urls = ["A Still.png", "B Noise.wav", "C Motion.mov"].map {
    samples.appendingPathComponent($0)
}

let pathList = NSPasteboard.PasteboardType("NSFilenamesPboardType")

func writers(for files: [URL], compatibility: Bool = true) -> [NSPasteboardWriting] {
    guard files.allSatisfy({
        $0.isFileURL && FileManager.default.isReadableFile(atPath: $0.path)
            && (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
    }) else { return [] }
    if !compatibility { return files.map { $0 as NSURL } }
    // 互換性の比較用。ファイル URL と一般 URL を 1 件ずつ明示する。
    return files.map { file in
        let item = NSPasteboardItem()
        item.setString(file.absoluteString, forType: .fileURL)
        item.setString(file.absoluteString, forType: .URL)
        return item
    }
}

func verifyURLs() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    for compatibility in [true, false] {
        for mask in 1...7 {
            let chosen = urls.enumerated().compactMap { (mask & (1 << $0.offset)) > 0 ? $0.element : nil }
            board.clearContents()
            let files = writers(for: chosen, compatibility: compatibility)
            precondition(files.count == chosen.count && board.writeObjects(files))
            let received = (board.pasteboardItems ?? []).compactMap {
                $0.string(forType: .fileURL).flatMap(URL.init(string:))
            }
            if compatibility {
                let paths = board.propertyList(forType: pathList) as? [String]
                precondition(paths == chosen.map { $0.path })
            }
            precondition(received == chosen && received.allSatisfy(\.isFileURL))
        }
    }
    precondition(writers(for: [urls[0], samples.appendingPathComponent("missing")]).isEmpty)
    print("PASS  2 modes x 7 selections, original file URLs, missing file")
}

func tint(_ dark: Int, _ light: Int) -> NSColor {
    NSColor(name: nil) { appearance in
        let c = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        return NSColor(srgbRed: CGFloat(c >> 16) / 255, green: CGFloat(c >> 8 & 255) / 255,
                       blue: CGFloat(c & 255) / 255, alpha: 1)
    }
}
let base = tint(0x191724, 0xfaf4ed)
let accent = tint(0xc4a7e7, 0x907aa9)
let text = tint(0xe0def4, 0x575279)

class DragPad: NSView, NSDraggingSource {
    var compatibility = true
    var selection: [URL] = [] { didSet { needsDisplay = true } }
    var report: (String) -> Void = { _ in }
    private var start: NSPoint?

    override func draw(_ dirty: NSRect) {
        (selection.isEmpty ? NSColor.disabledControlTextColor : accent).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        let title = selection.isEmpty ? "ファイルを選択" : "⠿   \(selection.count) 件をドラッグ"
        let style: [NSAttributedString.Key: Any] = [
            .foregroundColor: base, .font: NSFont.systemFont(ofSize: 15, weight: .semibold)
        ]
        let size = title.size(withAttributes: style)
        title.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2),
                   withAttributes: style)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { start = event.locationInWindow }
    override func mouseUp(with event: NSEvent) { start = nil }

    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        guard let from = start, hypot(p.x - from.x, p.y - from.y) >= 3, !selection.isEmpty else { return }
        start = nil
        let files = writers(for: selection, compatibility: compatibility)
        guard !files.isEmpty else {
            report("Samples 内のファイルを確認してください")
            return
        }
        let point = convert(p, from: nil)
        let items = files.enumerated().map { (index, file) -> NSDraggingItem in
            let item = NSDraggingItem(pasteboardWriter: file)
            let icon = NSWorkspace.shared.icon(forFile: selection[index].path)
            item.setDraggingFrame(NSRect(x: point.x - 18 + CGFloat(index) * 12, y: point.y - 16,
                                         width: 36, height: 36), contents: icon)
            return item
        }
        report("\(items.count) 件をドラッグ中")
        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        report(operation.isEmpty ? "キャンセルまたは受け取りなし" : "ドロップ完了　受け取り先を確認")
    }
}

class Probe: NSObject, NSApplicationDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 312, height: 361),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
    var checks = [NSButton]()
    let pad = DragPad(frame: NSRect(x: 20, y: 59, width: 272, height: 51))
    let pin = NSButton(checkboxWithTitle: "最前面", target: nil, action: nil)
    let mode = NSButton(checkboxWithTitle: "互換モード", target: nil, action: nil)
    let status = NSTextField(labelWithString: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "素材帖　／　受け渡しテスト"
        window.backgroundColor = base
        window.isReleasedWhenClosed = false
        let view = window.contentView!
        let heading = NSTextField(labelWithString: "Resolve に渡す")
        heading.frame = NSRect(x: 20, y: 305, width: 178, height: 30)
        heading.font = .systemFont(ofSize: 19, weight: .bold)
        heading.textColor = text
        view.addSubview(heading)
        pin.frame = NSRect(x: 213, y: 309, width: 80, height: 24)
        pin.target = self
        pin.action = #selector(updateLevel)
        pin.state = .on
        updateLevel()
        view.addSubview(pin)
        for (i, url) in urls.enumerated() {
            let button = NSButton(checkboxWithTitle: url.lastPathComponent, target: self,
                                  action: #selector(updateSelection))
            button.frame = NSRect(x: 19, y: 257 - 39 * i, width: 274, height: 30)
            button.state = .on
            button.font = .systemFont(ofSize: 15, weight: .medium)
            checks.append(button)
            view.addSubview(button)
        }
        mode.frame = NSRect(x: 19, y: 125, width: 125, height: 27)
        mode.target = self
        mode.action = #selector(updateSelection)
        mode.state = .on
        view.addSubview(mode)
        let reveal = NSButton(title: "Finder で表示", target: self, action: #selector(revealFiles))
        reveal.frame = NSRect(x: 148, y: 120, width: 150, height: 36)
        view.addSubview(reveal)
        status.frame = NSRect(x: 8, y: 20, width: 296, height: 21)
        status.alignment = .center
        status.font = .systemFont(ofSize: 12)
        status.textColor = text
        view.addSubview(status)
        view.addSubview(pad)
        pad.report = { [weak self] message in self?.status.stringValue = message }
        updateSelection()
        if let screen = window.screen {
            window.setFrameTopLeftPoint(NSPoint(x: screen.visibleFrame.maxX - 340,
                                                y: screen.visibleFrame.maxY - 90))
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc func updateLevel() {
        window.level = pin.state == .on ? .floating : .normal
    }

    @objc func revealFiles() {
        guard !pad.selection.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(pad.selection)
    }

    @objc func updateSelection() {
        pad.compatibility = mode.state == .on
        pad.selection = zip(checks, urls).compactMap { $0.state == .on ? $1 : nil }
        status.stringValue = "チェックした元ファイルだけを渡します"
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

if CommandLine.arguments.contains("--test") {
    verifyURLs()
} else {
    let app = NSApplication.shared
    let delegate = Probe()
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
