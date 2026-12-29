import SozaiCore
import SwiftUI

struct FolderSetup: View {
    @ObservedObject var model: LibraryModel
    @StateObject private var backup = BackupSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("素材のある場所").font(.largeTitle.bold())
            Text("「素材」が新しい素材の置き場です。外から追加するとここにコピーします。撮影映像が中にある場合は、両方を選んでから登録してください。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Library.allCases, id: \.self) { library in
                    folderRow(library)
                    if library != .works { Divider() }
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
                .disabled(model.draft.paths.isEmpty || model.catalog == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(32)
        .frame(minWidth: 620, idealWidth: 760, maxWidth: 830, minHeight: 460)
        .disabled(model.busy || backup.busy)
        .interactiveDismissDisabled(model.busy || backup.busy || model.draft != model.folders)
    }

    private func folderRow(_ library: Library) -> some View {
        HStack(spacing: 14) {
            Image(systemName: library.icon).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(library.title).font(.headline)
                    Text(status(library)).foregroundStyle(.secondary).font(.callout)
                }
                Text(model.draft.paths[library] ?? "未設定")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("選択…") { model.choose(library) }
                .accessibilityLabel(library.title + "のフォルダを選択")
        }
        .padding(16)
    }

    private func status(_ library: Library) -> String {
        if model.draft != model.folders { return "" }
        guard let result = model.results[library] else { return "" }
        switch result.state {
        case .ready: return "\(result.items.count) 件"
        case .unconfigured: return ""
        case .unavailable: return "未接続または場所が不明（台帳 \(result.items.count) 件）"
        case .unreadable: return "読み取り不可（台帳 \(result.items.count) 件）"
        }
    }
}
