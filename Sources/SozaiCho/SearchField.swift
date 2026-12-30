import SozaiCore
import SwiftUI

// 入力中の日本語変換と標準のテキスト編集はフィールドエディタに任せる。
struct SearchField: NSViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let navigate: (Int) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = Input()
        field.onFocus = { [weak coordinator = context.coordinator] in
            guard let coordinator, !coordinator.parent.focused else { return }
            coordinator.parent.focused = true
        }
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = "名前・タグ・メモ、type:audio など"
        field.setAccessibilityLabel("検索式")
        field.cell?.isScrollable = true
        field.usesSingleLineMode = true
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        let editor = field.currentEditor() as? NSTextView
        guard editor?.hasMarkedText() != true else { return }
        if field.stringValue != text {
            field.stringValue = text
            editor?.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        }
        if focused && editor == nil {
            DispatchQueue.main.async { [weak field] in
                guard let field, focused, field.currentEditor() == nil else { return }
                field.window?.makeFirstResponder(field)
            }
        } else if !focused && editor != nil {
            field.window?.makeFirstResponder(nil)
        }
    }

    // マウスでのフォーカスは最初の文字変更よりも早く発生する。
    private final class Input: NSTextField {
        var onFocus: (() -> Void)?
        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { onFocus?() }
            return accepted
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SearchField
        init(_ parent: SearchField) { self.parent = parent }

        func controlTextDidBeginEditing(_ notification: Notification) { parent.focused = true }
        func controlTextDidEndEditing(_ notification: Notification) { parent.focused = false }
        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            if selector == #selector(NSResponder.insertNewline(_:)) || selector == #selector(NSResponder.cancelOperation(_:)) {
                control.window?.makeFirstResponder(nil)
                return true
            }
            guard textView.selectedRange() == NSRange(location: textView.string.utf16.count, length: 0) else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): return parent.navigate(-1)
            case #selector(NSResponder.moveDown(_:)): return parent.navigate(1)
            case #selector(NSResponder.insertTab(_:)): return parent.navigate(0)
            default: return false
            }
        }
    }
}

struct SearchChips: View {
    @Binding var query: LibraryQuery
    let colors: Palette

    var body: some View {
        if let problem = query.problem {
            Label(problem, systemImage: "exclamationmark.circle")
                .font(.callout).foregroundStyle(colors.warning).fixedSize(horizontal: false, vertical: true)
        } else if !query.expression.isEmpty || query.sort != nil {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(query.chips) { chip in
                        if !chip.prefix.isEmpty { Text(chip.prefix) }
                        chipButton(chip.label, tint: chip.label.hasPrefix("-") ? colors.warning : colors.blue) {
                            query.removeChip(chip.id)
                        }
                        if !chip.suffix.isEmpty { Text(chip.suffix) }
                    }
                    if let sort = query.sort {
                        chipButton(sort.rawValue, tint: colors.secondary) { query.sort = nil }
                    }
                }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chipButton(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 210)
                Image(systemName: "xmark.circle.fill").imageScale(.small)
            }
            .font(.callout).foregroundStyle(tint).padding(.horizontal, 8).frame(height: 25)
            .background(tint.opacity(0.12), in: Capsule())
        }.help(title + " を外す").accessibilityLabel(title + " を外す")
    }
}
