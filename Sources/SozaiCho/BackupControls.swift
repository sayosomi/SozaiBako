import SozaiCore
import SwiftUI

@MainActor
final class BackupSession: ObservableObject {
    @Published var busy = false
    @Published var message: String?
    @Published var result: URL?

    private func choose(_ prompt: String, _ message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = prompt
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }

    func write(_ catalog: Catalog) {
        guard !busy, let parent = choose("保存先を選ぶ", "台帳・規約・個人設定を新規フォルダに保存します。原本やプレビューは含みません。") else { return }
        let date = Date.now.ISO8601Format().replacingOccurrences(of: ":", with: "-")
        let target = parent.appending(path: "SozaiBako " + date, directoryHint: .isDirectory)
        run {
            let preferences = try PersonalSettings(.standard)
            try await catalog.backup(to: target, preferences: preferences)
            self.message = "バックアップを保存し、内容を検証しました。"
            self.result = target
        }
    }

    func prepare() {
        guard !busy, let source = choose("バックアップを選ぶ", "SozaiBakoで保存したバックアップを選びます。現在の台帳は変更しません。"),
              let parent = choose("復元用コピーの保存先を選ぶ", "空の作業フォルダを選びます。中に SozaiCho を作ります。") else { return }
        run {
            try await Task.detached { try Catalog.restore(from: source, into: parent) }.value
            self.message = "検証済みです。⌘Q で終了し、Finder で ~/Library/Application Support の SozaiCho を別の場所へ保管してから、作成した SozaiCho をそこへ移してください。次回起動時に個人設定も復元します。"
            self.result = parent.appending(path: "SozaiCho", directoryHint: .isDirectory)
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        result = nil
        message = nil
        Task {
            defer { busy = false }
            do { try await action() }
            catch BackupError.occupied { message = "同名の項目があります。別の保存先を選んでください。" }
            catch BackupError.unsupported { message = "このバージョンで扱えない形式です。" }
            catch { message = "完了できませんでした。バックアップの内容と保存先の空き容量・アクセス権を確認してください。" }
        }
    }
}

struct BackupControls: View {
    @ObservedObject var session: BackupSession
    let catalog: Catalog?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("バックアップを作成…") {
                    if let catalog { session.write(catalog) }
                }.disabled(catalog == nil)
                Button("復元用コピーを作成…") { session.prepare() }
                if session.busy { ProgressView().controlSize(.small) }
                if let result = session.result {
                    Button("Finder で表示") { NSWorkspace.shared.activateFileViewerSelecting([result]) }
                }
            }
            Text(session.message ?? "台帳と個人設定を保存します。素材・作品の原本は別途保管してください。")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
        }
    }
}
