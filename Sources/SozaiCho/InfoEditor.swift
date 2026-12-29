import SozaiCore
import SwiftUI

private extension AssetField {
    var label: String {
        switch self {
        case .title: "表示名"
        case .tags: "タグ"
        case .author: "作者・配布者"
        case .source: "配布元 URL"
        case .acquired: "入手日"
        case .note: "メモ"
        }
    }

    var hint: String {
        switch self {
        case .title: "空欄ならファイル名を使います"
        case .tags: "BGM、静か、春"
        case .source: "https://…"
        case .acquired: "年-月-日（例 2026-04-01）"
        default: "任意"
        }
    }
}

@MainActor
final class InfoSession: ObservableObject, Identifiable {
    @Published var draft: InfoDraft
    @Published var error: String?
    @Published var saving = false
    let heading: String
    let shoot: Bool

    let focus: AssetField?

    init(_ assets: [Asset], focus: AssetField) {
        draft = InfoDraft(assets)
        shoot = assets.first?.library == .footage
        self.focus = assets.count == 1 ? (shoot ? .note : focus) : nil
        heading = assets.count == 1 ? assets[0].file.lastPathComponent : "\(assets.count) 件の素材を一括編集"
    }
}

struct InfoEditor: View {
    @ObservedObject var session: InfoSession
    @ObservedObject var model: LibraryModel
    @FocusState private var focused: AssetField?
    private var bulk: Bool { session.draft.ids.count > 1 }

    private var canSave: Bool { !model.busy && !session.saving && !session.draft.changes.isEmpty }

    private func save() {
        guard canSave else { return }
        Task { await model.saveInfo(session) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.heading).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
            Text(bulk ? "チェックした項目だけ、全件を同じ内容に置き換えます。空欄で保存すると消去します。"
                 : "ファイル名や保存場所は変わりません。未入力のままでも構いません。")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            ForEach(session.shoot ? [.note] : AssetField.allCases, id: \.self) { key in
                row(key)
            }
            if !session.shoot {
                Text("タグは読点かカンマで区切ります。配布元には公開ページの URL を使い、認証情報や期限付きリンクは含めないでください。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let error = session.error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("キャンセル") { model.info = nil }.keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .onAppear { focused = session.focus }
        .onKeyPress(keys: [.return], phases: .down) { press in
            guard !bulk, !session.shoot, press.modifiers == .command else { return .ignored }
            save()
            return .handled
        }
        .disabled(session.saving).interactiveDismissDisabled(session.saving)
        .padding(24).frame(width: 508).buttonStyle(.automatic)
    }

    private func row(_ key: AssetField) -> some View {
        let enabled = Binding(get: { session.draft.enabled.contains(key) }, set: { value in
            if value { session.draft.enabled.insert(key) } else { session.draft.enabled.remove(key) }
        })
        let content = Binding(get: { session.draft.fields[key] ?? "" },
                              set: { session.draft.fields[key] = $0 })
        let mixed = session.draft.mixed.contains(key)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group {
                if bulk { Toggle(key.label, isOn: enabled).toggleStyle(.checkbox) }
                else { Text(key.label) }
            }.frame(width: 108, alignment: .leading)
            TextField(mixed && !enabled.wrappedValue ? "内容はそれぞれ異なります" : key.hint,
                      text: content, axis: key == .note ? .vertical : .horizontal)
                .lineLimit(key == .note ? 3...5 : 1...1)
                .textFieldStyle(.roundedBorder).accessibilityLabel(key.label)
                .focused($focused, equals: key)
                .disabled(bulk && !enabled.wrappedValue)
        }
    }
}
