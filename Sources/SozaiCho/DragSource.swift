import SozaiCore
import SwiftUI

/// SwiftUI のボタンに重ね、クリックと外部へのドラッグをマウス移動量で区別する。
struct DragSource: NSViewRepresentable {
    struct Identity: Equatable {
        let library: Library
        let asset: Int64?
        let original: URL?
        let compact: Bool
        let multiple: Bool
        var transfer: TransferPlan? = nil
    }

    let identity: Identity
    let files: () -> [URL]
    let failure: () -> Void
    var scrub: ((Double?) -> Void)?
    var click: (NSEvent.ModifierFlags) -> Void = { _ in }
    var contextMenu: (() -> FileMenuPresentation?)? = nil

    func makeNSView(context: Context) -> FileDragView { FileDragView() }

    func updateNSView(_ view: FileDragView, context: Context) {
        let changed = (view.source?.scrub != nil) != (scrub != nil)
        view.updateSource(self)
        if changed { view.updateTrackingAreas() }
    }
}

final class FileDragView: NSView, NSDraggingSource {
    private(set) var source: DragSource?
    private var gesture = RowPointerGesture()
    var presentContextMenu: (NSMenu, NSEvent, NSView) -> Void = { menu, event, view in
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }

    func updateSource(_ next: DragSource) {
        // 表示行・版・モードが押下後に変わったら以前の操作を確定しない。
        if source?.identity != next.identity { gesture.cancel() }
        source = next
    }

    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking); self.tracking = nil }
        guard source?.scrub != nil else { return }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited,
                                  .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    private func point(_ event: NSEvent) {
        guard let scrub = source?.scrub, bounds.width > 0 else { return }
        scrub(convert(event.locationInWindow, from: nil).x / bounds.width)
    }

    override func mouseEntered(with event: NSEvent) { point(event) }
    override func mouseMoved(with event: NSEvent) { point(event) }
    override func mouseExited(with event: NSEvent) { source?.scrub?(nil) }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        let primary = event.buttonNumber == 0 && !event.modifierFlags.contains(.control)
        if event.buttonNumber == 0 && event.modifierFlags.contains(.control) {
            gesture.cancel()
            if showContextMenu(event) { return }
        }
        gesture.press(at: event.locationInWindow, primary: primary)
        if primary { point(event) }
    }

    override func rightMouseDown(with event: NSEvent) {
        gesture.cancel()
        if !showContextMenu(event) { super.rightMouseDown(with: event) }
    }

    private func showContextMenu(_ event: NSEvent) -> Bool {
        guard let menu = source?.contextMenu?()?.nativeMenu() else { return false }
        presentContextMenu(menu, event, self)
        return true
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        let primary = event.buttonNumber == 0 && !event.modifierFlags.contains(.control)
        if gesture.release(at: event.locationInWindow, inside: inside, primary: primary) {
            source?.click(event.modifierFlags)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        guard gesture.drag(to: p), let source else { return }
        source.scrub?(nil)
        let urls = source.files()
        let payload = OriginalFiles.writers(for: urls)
        guard !payload.isEmpty else { source.failure(); return }

        let point = convert(p, from: nil)
        let items = payload.enumerated().map { index, file in
            let item = NSDraggingItem(pasteboardWriter: file)
            let icon = NSWorkspace.shared.icon(forFile: urls[index].path)
            let frame = NSRect(x: point.x - 18 + CGFloat(min(index, 3)) * 12,
                               y: point.y - 16, width: 36, height: 36)
            item.setDraggingFrame(frame, contents: icon)
            return item
        }
        beginDraggingSession(with: items, event: event, source: self)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        gesture.cancel()
        source?.scrub?(nil)
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}
