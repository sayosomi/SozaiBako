import SozaiCore
import SwiftUI

/// SwiftUI の同じ一覧を表示したまま、ウィンドウの位置と前面表示だけを切り替える。
@MainActor
final class PanelController: NSObject, ObservableObject {
    @Published private(set) var compact = false
    @Published var details = false
    @Published var pinned = UserDefaults.standard.object(forKey: "compact.pin") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(pinned, forKey: "compact.pin")
            updateLevel()
        }
    }

    private weak var window: NSWindow?
    weak var scroller: NSScrollView?
    private var previous: NSRunningApplication?
    private var changing = false
    private var frameKey: String { compact ? "compact.frame" : "normal.frame" }

    func attach(_ window: NSWindow) {
        guard self.window !== window else { return }
        self.window = window
        window.tabbingMode = .disallowed
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(closing), name: NSWindow.willCloseNotification, object: window)
        center.addObserver(self, selector: #selector(closing), name: NSApplication.willTerminateNotification, object: nil)
        center.addObserver(self, selector: #selector(save), name: NSApplication.willHideNotification, object: nil)
        restore()
    }

    @objc private func closing() {
        save()
        NotificationCenter.default.removeObserver(self)
        window = nil
    }

    @objc private func save() {
        guard let window, !changing, !window.styleMask.contains(.fullScreen), !window.isMiniaturized else { return }
        UserDefaults.standard.set(NSStringFromRect(window.frame), forKey: frameKey)
    }

    private func restore() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let saved = UserDefaults.standard.string(forKey: frameKey).map { NSRectFromString($0) }
        let frame = PanelGeometry.frame(saved: saved, compact: compact, screen: screen.visibleFrame)
        updateLevel()
        window.setFrame(frame, display: true)
        changing = false
    }

    private func updateLevel() {
        window?.level = compact && pinned ? .floating : .normal
        window?.collectionBehavior = compact ? [.moveToActiveSpace, .fullScreenAuxiliary] : [.fullScreenPrimary]
    }

    func switchMode() {
        guard let window, !changing, !window.styleMask.contains(.fullScreen) else { return }
        save()
        let fraction = scroller.flatMap { scroll -> CGFloat? in
            let remaining = (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height
            guard remaining > 0 else { return nil }
            return min(1, max(0, scroll.documentVisibleRect.minY / remaining))
        }
        changing = true
        details = false
        compact.toggle()
        // SwiftUI が新しい最小サイズを反映した後でフレームを戻す。
        DispatchQueue.main.async { [weak self] in
            self?.restore()
            // 列数変更後も同じ位置に戻す。上下端は少しもずらさない。
            DispatchQueue.main.async {
                guard let fraction, let scroll = self?.scroller, let content = scroll.documentView else { return }
                let range = max(0, content.bounds.height - scroll.contentView.bounds.height)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: range * fraction))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
    }

    func call() {
        guard let window else { return }
        if NSApp.isActive && window.isVisible && !window.isMiniaturized {
            if window.attachedSheet != nil { return }
            if compact { hide() } else { switchMode() }
            return
        }
        if let front = NSWorkspace.shared.frontmostApplication, front != .current {
            previous = front
        }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if !compact && window.attachedSheet == nil { switchMode() }
        NSApp.unhide(nil)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func hide() {
        details = false
        let target = previous
        previous = nil
        NSApp.hide(nil)
        if let target, !target.isTerminated { target.activate(options: []) }
    }
}

struct WindowReader: NSViewRepresentable {
    let panel: PanelController
    let keys: KeyController

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = view.window {
                panel.attach(window)
                keys.attach(window, panel: panel)
            }
        }
    }
}

/// コンパクト表示の詳細だけをキー操作の対象に加える。
struct DetailReference: NSViewRepresentable {
    let keys: KeyController
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) { keys.detailView = view }
}

struct ScrollReference: NSViewRepresentable {
    let panel: PanelController
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            if let scroll = view.enclosingScrollView { panel.scroller = scroll }
        }
    }
}
