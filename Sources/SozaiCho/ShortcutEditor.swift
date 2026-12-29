import SozaiCore
import SwiftUI

struct ShortcutMenu: Commands {
    @ObservedObject var keys: KeyController

    var body: some Commands {
        CommandMenu("素材の操作") {
            Button("キーボードショートカット…") { keys.editing = true }
                .disabled(keys.editing)
            Divider()
            ForEach(KeyAction.allCases, id: \.self) { action in
                Button(keys.help(action.rawValue, action)) {
                    keys.actions.send(action)
                }
                .disabled(keys.editing || keys.disabledDetails.contains(action))
            }
        }
    }
}

struct ShortcutEditor: View {
    @ObservedObject var keys: KeyController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("キーボードショートカット").font(.title2.bold())
            Text("キーのボタンを押してから、新しい組み合わせを入力します。配列を切り替えたときに、同じ文字と同じキー位置のどちらを使うか選べます。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(KeyAction.allCases, id: \.self) { action in
                        row(action)
                        Divider()
                    }
                }
            }
            if let message = keys.message {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            HStack {
                Button("すべて初期値に戻す") { keys.reset() }
                Spacer()
                if keys.recording != nil {
                    Button("入力を中止") { keys.record(nil) }
                }
                Button("閉じる") { keys.editing = false }
            }
        }
        .padding(22).frame(width: 580, height: 560)
        .buttonStyle(.automatic)
        .interactiveDismissDisabled(keys.recording != nil)
        .onDisappear { keys.record(nil) }
    }

    private func row(_ action: KeyAction) -> some View {
        let current = keys.config.bindings[action]
        let recording = keys.recording == action
        let label = current.map(keys.layout.name) ?? "未設定"
        let byPosition = Binding<Bool>(get: {
            if case .position = current?.match { return true }
            return false
        }, set: { keys.usePosition(action, enabled: $0) })
        return VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(action.rawValue).frame(maxWidth: .infinity, alignment: .leading)
                Button { keys.record(recording ? nil : action) } label: {
                    Text(recording ? "入力待ち…" : label).frame(width: 92)
                }
                .accessibilityLabel(action.rawValue + " " + label + " を変更")
                Picker("基準", selection: byPosition) {
                    Text("文字").tag(false)
                    Text("位置").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 100)
                .disabled(current == nil || keys.recording != nil)
                Button("解除") { keys.assign(action, nil) }.disabled(current == nil)
                Button("初期値") { keys.assign(action, action.initial) }
            }
            .padding(.vertical, 3)
            if let issue = keys.issue(action) {
                Text(issue).font(.caption).foregroundStyle(.red)
            }
        }
    }
}
