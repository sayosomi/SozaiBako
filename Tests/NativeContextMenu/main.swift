import AppKit
import SozaiCore

@main
@MainActor
struct NativeContextMenuCheck {
    static func main() async throws {
        // No normal application or window is started. Menus are intercepted before AppKit presents them.
        _ = NSApplication.shared
        var presented: [NSMenu] = []
        var invoked: [FileContextAction] = []
        var activated = 0, drags = 0, failures = 0
        var name = "snapshot A"
        let view = FileDragView(frame: CGRect(x: 0,y: 0,width: 200,height: 60))
        view.presentContextMenu = { menu, _, _ in presented.append(menu) }
        let identity = DragSource.Identity(library: .materials, asset: 1, original: nil, compact: true, multiple: false)
        view.updateSource(DragSource(identity: identity, files: { drags += 1; return [] }, failure: { failures += 1 },
                                     click: { _ in activated += 1 }, contextMenu: {
            FileMenuPresentation(title: name, actions: FileContextAction.fileActions + [.details,.trash]) { invoked.append($0) }
        }))
        func event(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = [], point: CGPoint = CGPoint(x: 10,y: 10)) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        // Existing primary gesture is cancelled by a secondary click even if a release arrives afterwards.
        view.mouseDown(with: event(.leftMouseDown))
        view.rightMouseDown(with: event(.rightMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
        precondition(presented.count == 1 && activated == 0 && drags == 0 && failures == 0)
        precondition(presented[0].items.first?.title == "snapshot A")
        precondition(presented[0].items.filter { !$0.isSeparatorItem }.dropFirst().map(\.title) ==
            (FileContextAction.fileActions + [.details,.trash]).map(\.rawValue))
        print("PASS native right click cancels previous primary gesture, no playback/drag")
        name = "snapshot B"
        view.mouseDown(with: event(.leftMouseDown, flags: .control))
        view.mouseDragged(with: event(.leftMouseDragged, flags: .control, point: CGPoint(x: 80,y: 10)))
        view.mouseUp(with: event(.leftMouseUp, flags: .control))
        precondition(presented.count == 2 && presented[1].items.first?.title == "snapshot B")
        precondition(activated == 0 && drags == 0 && failures == 0 && invoked.isEmpty)
        print("PASS control click native menu, no playback/drag/action")
        let chosen = presented[1].items.first { $0.title == FileContextAction.openDefault.rawValue }!
        precondition(NSApp.sendAction(chosen.action!, to: chosen.target, from: chosen))
        await Task.yield()
        precondition(invoked == [.openDefault])
        print("PASS native selected command only")
        view.mouseDown(with: event(.leftMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
        precondition(activated == 1 && presented.count == 2)
        print("PASS ordinary primary click preserved")
        let button = ContextMenuButtonView(frame: CGRect(x: 0,y: 0,width: 25,height: 28))
        var footerMenus: [NSMenu] = []
        var footerRequests = 0
        button.presentMenu = { menu, _ in footerMenus.append(menu) }
        button.presentation = {
            footerRequests += 1
            return FileMenuPresentation(title: name, actions: FileContextAction.fileActions + [.details,.trash]) { invoked.append($0) }
        }
        button.isEnabled = false
        button.showMenu(nil)
        precondition(footerRequests == 0 && footerMenus.isEmpty)
        button.isEnabled = true
        button.showMenu(nil)
        precondition(footerRequests == 1 && footerMenus.count == 1 && footerMenus[0].items.first?.title == "snapshot B")
        precondition(footerMenus[0].items.map(\.title) == presented[1].items.map(\.title))
        name = "snapshot C"
        button.showMenu(nil)
        precondition(footerMenus.last?.items.first?.title == "snapshot C" && invoked == [.openDefault])
        print("PASS native footer zero disabled, fresh selection, same commands, cancel no action")
        let attachment = FileMenuPresentation(title: "voice.txt", actions: FileContextAction.fileActions) { invoked.append($0) }
        precondition(attachment.nativeMenu().items.dropFirst().map(\.title) == FileContextAction.fileActions.map(\.rawValue))
        print("PASS detail attachment menu contains file actions only")
    }
}
