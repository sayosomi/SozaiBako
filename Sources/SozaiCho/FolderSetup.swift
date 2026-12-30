import SozaiCore
import SwiftUI

struct FolderSetup: View {
    @ObservedObject var model: LibraryModel
    @StateObject private var backup = BackupSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("素材のある場所").font(.largeTitle.bold())
            Text("「素材」が新しい素材の置き場です。外から追加するとここにコピーします。撮影映像・写真をそれぞれ登録できます。入れ子のフォルダは最も深い設定に所属します。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(FolderRoot.allCases, id: \.self) { root in
                    folderRow(root)
                    if root != .works { Divider() }
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            BackupControls(session: backup, catalog: model.catalog)
                .disabled(model.draft != model.folders)
            if let message = model.setupError {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                Button(model.draft == model.folders ? "閉じる" : "キャンセル") {
                    model.setup = false
                }
                .keyboardShortcut(.cancelAction)
                if model.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(model.folders == model.draft ? "すべて再読み込み" : "登録して読み込む") {
                    Task { await model.apply() }
                }
                .disabled(model.draft.rootPaths.isEmpty || model.catalog == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(32)
        .frame(minWidth: 620, idealWidth: 760, maxWidth: 830, minHeight: 460)
        .disabled(model.busy || backup.busy)
        .interactiveDismissDisabled(model.busy || backup.busy || model.draft != model.folders)
    }

    private func folderRow(_ root: FolderRoot) -> some View {
        HStack(spacing: 14) {
            Image(systemName: root.icon).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(root.title).font(.headline)
                    Text(status(root)).foregroundStyle(.secondary).font(.callout)
                }
                Text(model.draft.path(for: root) ?? "未設定")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            if root == .photos, model.draft.photoPath != nil {
                Button("解除") { model.draft.photoPath = nil }.accessibilityLabel("撮影写真フォルダを解除")
            }
            Button("選択…") { model.chooseRoot(root) }
                .accessibilityLabel(root.title + "のフォルダを選択")
        }
        .padding(16)
    }

    private func status(_ root: FolderRoot) -> String {
        if model.draft != model.folders { return "" }
        guard let result = model.results[root.library] else { return "" }
        let count = result.items.filter { FolderRoot.of($0) == root }.count
        switch result.state(for: root) {
        case .ready: return "\(count) 件"
        case .unconfigured: return ""
        case .unavailable: return "未接続または場所が不明（台帳 \(count) 件）"
        case .unreadable: return "読み取り不可（台帳 \(count) 件）"
        }
    }
}
