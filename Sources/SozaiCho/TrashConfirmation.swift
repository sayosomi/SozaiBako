import SozaiCore
import SwiftUI

@MainActor
final class TrashSession: ObservableObject, Identifiable {
    @Published var request: TrashSelection
    @Published var plan: TrashPlan
    @Published var executing = false
    @Published var refresh: TrashRefresh?
    @Published var error: String?

    init(request: TrashSelection, plan: TrashPlan) {
        self.request = request
        self.plan = plan
    }
}

/// 初期のボタンは常にキャンセル。付属を個別に外す操作も設けない。
struct TrashConfirmation: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var session: TrashSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let refresh = session.refresh {
                result(refresh)
            } else {
                confirmation
            }
        }
        .padding(22).frame(width: 440)
        .buttonStyle(.automatic)
        .interactiveDismissDisabled(session.executing)
        .onExitCommand {
            if !session.executing { model.trashSession = nil }
        }
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ゴミ箱に入れますか？").font(.title2.bold())
            if session.request.canChooseWholeWork {
                Picker("対象範囲", selection: Binding(get: { session.request.scope }, set: { value in
                    Task { await model.changeTrashScope(session, to: value) }
                })) {
                    ForEach(TrashScope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).disabled(session.executing)
                Text("使用素材・撮影映像や編集プロジェクトは対象外です。").font(.caption)
            }
            Text("\(session.plan.targets.count) 件 ・ 計 \(session.plan.fileCount) ファイル")
                .font(.headline).monospacedDigit()
            Text("原本と確定済みの付属をまとめて移動します。台帳の情報や使用履歴は残ります。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(session.plan.groups.indices, id: \.self) { index in
                        let group = session.plan.groups[index]
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title).font(.headline)
                            ForEach(group.entries.indices, id: \.self) { index in
                                let entry = group.entries[index]
                                fileRow(entry.file, role: entry.role.rawValue + (session.plan.isOutsideManagedFolders(entry.file) ? " · 管理フォルダ外" : ""))
                            }
                        }
                        .padding(.bottom, 4)
                        Divider()
                    }
                    if !session.plan.usage.isEmpty {
                        Label("使用中の作品でリンクが切れる可能性があります。", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).font(.callout.bold())
                        ForEach(session.plan.usage.indices, id: \.self) { index in
                            let warning = session.plan.usage[index]
                            Text(warning.title + " ／ " + warning.versionName).font(.callout.bold())
                            Text(warning.files.map(\.lastPathComponent).joined(separator: "、")).font(.caption)
                        }
                    }
                    ForEach(session.plan.sharing.indices, id: \.self) { index in
                        let sharing = session.plan.sharing[index]
                        Label((sharing.includesUnselected ? "対象外との共有： " : "共有： ") + sharing.file.lastPathComponent,
                              systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                        Text(sharing.owners.joined(separator: "、")).font(.caption)
                    }
                    issues(session.plan.issues)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 270)
            if let error = session.error { Text(error).foregroundStyle(.red).font(.callout) }
            if !session.plan.canExecute {
                Text("移動できない理由を解消して、改めて確認してください。").foregroundStyle(.red).font(.callout)
            }
            HStack {
                if session.executing { ProgressView().controlSize(.small); Text("移動・再読み込み中…").font(.caption) }
                Spacer()
                Button("キャンセル") { model.trashSession = nil }
                    .keyboardShortcut(.defaultAction).disabled(session.executing)
                Button("ゴミ箱に入れる", role: .destructive) {
                    Task { await model.confirmTrash(session) }
                }.disabled(!session.plan.canExecute || session.executing || session.error != nil)
            }
        }
    }

    private func result(_ refresh: TrashRefresh) -> some View {
        let report = refresh.result
        let failed = report.files.filter { if case .failed = $0.status { true } else { false } }.count
        let remaining = report.files.filter { $0.status == .unprocessed }.count
        return VStack(alignment: .leading, spacing: 12) {
            Text(report.outcome == .completed ? "ゴミ箱に移動しました" :
                    report.outcome == .blocked ? "移動を開始できませんでした" : "移動を中断しました")
                .font(.title2.bold())
            Text("移動済み \(report.moved.count) ・ 失敗 \(failed) ・ 未処理 \(remaining)")
                .font(.headline).monospacedDigit()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.files.indices, id: \.self) { index in
                        let item = report.files[index]
                        switch item.status {
                        case .moved(let receipt):
                            fileRow(item.file, role: "移動済み")
                            Text("移動先： " + receipt.destination.file.path)
                                .font(.caption).textSelection(.enabled)
                            Button("Finder で移動先を確認") {
                                NSWorkspace.shared.activateFileViewerSelecting([receipt.destination.file])
                            }.font(.caption)
                        case .failed(let message, let destination):
                            fileRow(item.file, role: "失敗")
                            Text(message).foregroundStyle(.red).font(.caption)
                            if let destination {
                                Text("報告された場所（未確認）： " + destination.path).font(.caption).textSelection(.enabled)
                            }
                        case .unprocessed:
                            fileRow(item.file, role: "未処理")
                        }
                        Divider()
                    }
                    issues(report.issues)
                    if let error = refresh.refreshError { Text(error).foregroundStyle(.red).font(.callout) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 260)
            if !report.moved.isEmpty {
                Text("戻すときは Finder のゴミ箱で移動済みの原本を確認して「戻す」を選び、SozaiBako を再読み込みしてください。元の場所に別ファイルがある場合は上書きしないでください。")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("閉じる") { model.trashSession = nil }.keyboardShortcut(.defaultAction)
            }
        }
    }

    private func fileRow(_ file: URL, role: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(role + " · " + file.lastPathComponent, systemImage: "doc").font(.callout)
            Text(file.deletingLastPathComponent().path).font(.caption2).foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
    }

    private func issues(_ items: [TrashIssue]) -> some View {
        ForEach(items.indices, id: \.self) { index in
            let issue = items[index]
            VStack(alignment: .leading, spacing: 3) {
                Label(issue.message, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                if let file = issue.file { Text(file.path).font(.caption2).textSelection(.enabled) }
            }
        }
    }
}
