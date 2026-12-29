import SozaiCore
import SwiftUI

struct ExportStatus: View {
    @ObservedObject var model: LibraryModel
    let colors: Palette

    var body: some View {
        let report = model.exportReport
        if model.workWatchUnavailable || model.exportError {
            Text("書き出しを自動検出できません。再読み込みしてください。")
                .font(.callout).foregroundStyle(colors.warning)
        }
        if !report.conflicts.isEmpty || !report.incomplete.isEmpty {
            HStack {
                if !report.conflicts.isEmpty {
                    files(report.conflicts, "組み合わせを要確認", "動画と DRT を確認し、版の編集で指定してください")
                }
                if !report.incomplete.isEmpty {
                    files(report.incomplete, "読み取り待ち", "書き込み中または未対応です。完了後に再読み込みできます")
                }
            }.font(.callout).foregroundStyle(colors.warning)
        }
    }

    private func files(_ files: [URL], _ label: String, _ message: String) -> some View {
        Menu("\(label) \(files.count) 件") {
            Text(message)
            Divider()
            ForEach(files, id: \.self) { file in
                Button(file.deletingLastPathComponent().lastPathComponent + " / " + file.lastPathComponent) {
                    NSWorkspace.shared.activateFileViewerSelecting([file])
                }.help(file.path)
            }
        }.fixedSize()
    }
}
