import SozaiCore
import SwiftUI

@MainActor
final class TagSession: ObservableObject, Identifiable {
    let assets: [Asset]
    let choices: TagChoices
    let materialGroupClaims: MaterialGroupClaims?
    @Published var recent: [String] = []
    @Published var query = "" { didSet { cursor = 0; navigated = false } }
    private var navigated = false
    @Published var cursor = 0
    @Published var edit = TagEdit()
    @Published var error: String?

    init(_ assets: [Asset], among items: [Asset], materialGroupClaims: MaterialGroupClaims? = nil) {
        self.assets = assets
        self.materialGroupClaims = materialGroupClaims
        choices = TagChoices(assets, among: items)
    }

    var options: (recent: [String], more: [String]) { choices.suggestions(query, recent: recent) }

    func choose(_ tag: String) {
        edit.toggle(tag)
        query = ""
    }

    func navigate(_ step: Int) {
        let list = options.recent + options.more
        guard !list.isEmpty else { return }
        cursor = (cursor + step + list.count) % list.count
        navigated = true
    }

    func submit() {
        let list = options.recent + options.more
        if (query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || navigated), list.indices.contains(cursor) {
            choose(list[cursor])
            return
        }
        guard let tags = TagText.input(query), !tags.isEmpty else { return }
        edit.addTags(tags.map(choices.canonical))
        query = ""
    }
}

// フィールドエディタが処理した日本語の変換操作は候補選択に使わない。
struct TagSearch: NSViewRepresentable {
    @ObservedObject var session: TagSession

    func makeCoordinator() -> Coordinator { Coordinator(session) }
    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField()
        field.placeholderString = "BGM 静か 春"
        field.setAccessibilityLabel("タグを検索・新しく作成（スペース区切り）")
        field.bezelStyle = .roundedBezel
        field.delegate = context.coordinator
        field.lineBreakMode = .byTruncatingTail
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        if (field.currentEditor() as? NSTextView)?.hasMarkedText() != true && field.stringValue != session.query {
            field.stringValue = session.query
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        let session: TagSession
        init(_ session: TagSession) { self.session = session }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { session.query = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): session.navigate(-1)
            case #selector(NSResponder.moveDown(_:)): session.navigate(1)
            case #selector(NSResponder.insertNewline(_:)): session.submit()
            default: return false
            }
            return true
        }
    }
}
