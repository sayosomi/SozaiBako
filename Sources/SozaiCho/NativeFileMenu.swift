import SozaiCore
import SwiftUI

/// ネイティブ右クリックと選択欄のボタンで、同じ項目・固定した操作対象を用いる。
@MainActor
struct FileMenuPresentation {
    let title: String
    let actions: [FileContextAction]
    let perform: (FileContextAction) -> Void

    func nativeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let header = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        for action in actions {
            if action == .details || action == .trash { menu.addItem(.separator()) }
            let invocation = MenuInvocation { perform(action) }
            let item = NSMenuItem(title: action.rawValue, action: #selector(MenuInvocation.invoke(_:)), keyEquivalent: "")
            item.target = invocation
            item.representedObject = invocation
            menu.addItem(item)
        }
        return menu
    }
}

@MainActor
private final class MenuInvocation: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func invoke(_ sender: Any?) {
        // メニューを閉じてからシート等の画面を切り替える。
        Task { @MainActor in action() }
    }
}

struct FileMenuRows: View {
    let presentation: FileMenuPresentation
    var body: some View {
        Text(presentation.title)
        ForEach(presentation.actions, id: \.self) { action in
            if action == .details || action == .trash { Divider() }
            Button(action.rawValue, role: action == .trash ? .destructive : nil) {
                presentation.perform(action)
            }
        }
    }
}

/// ボタンを実際に押したときだけ対象を固定する。NSMenu の標準の閉じ方・位置調整を使う。
struct ContextMenuButton: NSViewRepresentable {
    let enabled: Bool
    let presentation: () -> FileMenuPresentation?

    func makeNSView(context: Context) -> ContextMenuButtonView {
        let button = ContextMenuButtonView(frame: .zero)
        button.isBordered = false
        button.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "選択中の原本の操作")
        button.imagePosition = .imageOnly
        button.target = button
        button.action = #selector(ContextMenuButtonView.showMenu(_:))
        button.toolTip = "選択中の原本の操作"
        button.setAccessibilityLabel("選択中の原本の操作")
        return button
    }

    func updateNSView(_ view: ContextMenuButtonView, context: Context) {
        view.isEnabled = enabled
        view.presentation = presentation
    }
}

@MainActor
final class ContextMenuButtonView: NSButton {
    var presentation: (() -> FileMenuPresentation?)?
    var presentMenu: (NSMenu, NSView) -> Void = { menu, view in
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.maxY), in: view)
    }
    @objc func showMenu(_ sender: Any?) {
        guard isEnabled, let menu = presentation?()?.nativeMenu() else { return }
        presentMenu(menu, self)
    }
}
