import SozaiCore
import SwiftUI

/// SwiftUI のボタンに重ね、クリックと外部へのドラッグをマウス移動量で区別する。
struct DragSource: NSViewRepresentable {
    let files: () -> [URL]
    let failure: () -> Void
    var click: (NSEvent.ModifierFlags) -> Void = { _ in }

    func makeNSView(context: Context) -> FileDragView { FileDragView() }

    func updateNSView(_ view: FileDragView, context: Context) {
        view.source = self
    }
}

final class FileDragView: NSView, NSDraggingSource {
    var source: DragSource?
    private var start: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        start = event.locationInWindow
    }

    override func mouseUp(with event: NSEvent) {
        guard start != nil else { return }
        start = nil
        if bounds.contains(convert(event.locationInWindow, from: nil)) {
            source?.click(event.modifierFlags)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = event.locationInWindow
        guard let from = start, hypot(p.x - from.x, p.y - from.y) >= 3, let source else { return }
        start = nil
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

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }
}
