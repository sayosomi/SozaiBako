import SozaiCore
import SwiftUI

@MainActor
final class RestoreTrashSession: ObservableObject, Identifiable {
    let plan: TrashRestorePlan
    @Published var executing = false
    @Published var refresh: TrashRestoreRefresh?
    @Published var error: String?

    init(plan: TrashRestorePlan) { self.plan = plan }
}

struct RestoreTrashConfirmation: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var session: RestoreTrashSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let refresh = session.refresh { result(refresh) }
            else { confirmation }
        }.padding(22).frame(width: 440).buttonStyle(.automatic)
            .interactiveDismissDisabled(session.executing)
            .onExitCommand { if !session.executing { model.restoreTrashSession = nil } }
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("直前の移動を戻しますか？").font(.title2.bold())
            Text("実際に移動した \(session.plan.items.count) ファイル").font(.headline)
            Text("元の場所と原本を再確認します。同名の別ファイルには上書きしません。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(session.plan.items.indices, id: \.self) { index in
                        let item = session.plan.items[index]
                        switch item.availability {
                        case .ready: fileRow(item.entry, "復元対象")
                        case .alreadyRestored: fileRow(item.entry, "手動で復元済み")
                        case .blocked(let reason):
                            fileRow(item.entry, "保留", reason: reason, finder: true)
                        }
                        Divider()
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 270)
            if session.plan.items.contains(where: { if case .blocked = $0.availability { true } else { false } }) {
                Text("保留理由を解消してから、改めて「直前の移動を戻す」を開いてください。手動で戻した同じ原本は再読み込みで確認できます。")
                    .font(.callout).foregroundStyle(.orange)
            } else if !session.plan.canMove {
                Text("すべて手動で戻した元の原本です。再照合して記録を更新します。").font(.callout)
            }
            if let error = session.error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                if session.executing { ProgressView().controlSize(.small) }
                Spacer()
                Button("キャンセル") { model.restoreTrashSession = nil }
                    .keyboardShortcut(.defaultAction).disabled(session.executing)
                Button(session.plan.canMove ? "元の場所へ戻す" : "復元済みを確認") {
                    Task { await model.confirmRestoreTrash(session) }
                }.disabled(!session.plan.canExecute || session.executing || session.error != nil)
            }
        }
    }

    private func result(_ refresh: TrashRestoreRefresh) -> some View {
        let report = refresh.result
        return VStack(alignment: .leading, spacing: 12) {
            Text(report.outcome == .completed ? "復元しました" : "復元を保留しました").font(.title2.bold())
            Text("復元済み \(report.restoredCount) ・ 未復元 \(report.files.count - report.restoredCount)")
                .font(.headline).monospacedDigit()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.files.indices, id: \.self) { index in
                        let item = report.files[index]
                        switch item.status {
                        case .restored: fileRow(item.entry, "復元済み")
                        case .alreadyRestored: fileRow(item.entry, "手動で復元済み")
                        case .failed(let reason): fileRow(item.entry, "未復元", reason: reason, finder: true)
                        case .unprocessed: fileRow(item.entry, "未処理", finder: true)
                        }
                        Divider()
                    }
                    ForEach(report.issues.indices, id: \.self) { index in
                        Text(report.issues[index].message).foregroundStyle(.orange).font(.callout)
                    }
                    if !refresh.refreshErrors.isEmpty {
                        Text("一部の画面を再読み込みできませんでした。接続状態を確認して再読み込みしてください。")
                            .foregroundStyle(.orange).font(.callout)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 270)
            if report.restoredCount < report.files.count || report.recordingFailed {
                Text("未復元の理由を解消した後、もう一度「直前の移動を戻す」を開いてください。戻した原本を再移動することはありません。")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("閉じる") { model.restoreTrashSession = nil }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func fileRow(_ entry: TrashRestoreEntry, _ title: String, reason: String? = nil, finder: Bool = false) -> some View {
        let receipt = entry.receipt
        return VStack(alignment: .leading, spacing: 4) {
            Label(title + " · " + receipt.original.file.lastPathComponent, systemImage: "doc").font(.callout.bold())
            Text("移動先： " + receipt.destination.file.path).font(.caption2).textSelection(.enabled)
            Text("元の場所： " + receipt.original.file.path).font(.caption2).textSelection(.enabled)
            if let reason { Text(reason).foregroundStyle(.orange).font(.caption) }
            if finder {
                Button("Finder で記録された移動先を確認") {
                    NSWorkspace.shared.activateFileViewerSelecting([receipt.destination.file])
                }.font(.caption)
                Text("Finder のゴミ箱で原本を確認してください。別ファイルは上書き・削除しないでください。")
                    .font(.caption)
            }
        }
    }
}
