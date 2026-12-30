import SozaiCore
import SwiftUI

/// 確定済み付属の単体受け渡し。クリックは Finder 表示、ドラッグは最新の組だけ。
struct CompanionFileLink: View {
    @ObservedObject var model: LibraryModel
    let asset: Asset
    let bodyFile: URL
    let role: CompanionRole
    let file: URL
    let compact: Bool
    let colors: Palette

    var body: some View {
        Button { model.revealDetailFile(asset, file: file, kind: .confirmed(role)) } label: {
            Label(file.lastPathComponent, systemImage: "folder")
                .foregroundStyle(colors.blue).lineLimit(1).truncationMode(.middle)
        }.help(file.path)
        .overlay {
            DragSource(identity: .init(library: asset.library, asset: asset.id, original: file,
                                       compact: compact, multiple: model.selection.multiple,
                                       transfer: TransferPlan(targets: [asset], original: { _ in bodyFile })), files: {
                model.dragFailed = false
                model.dragFailureReason = nil
                guard !model.busy, model.library == asset.library, model.chosen.count == 1,
                      let selected = model.selected, selected.id == asset.id,
                      model.original(selected) == bodyFile else { return [] }
                let result: [URL]
                if role == .drt {
                    result = TransferPlan.verifiedWorkDRT(asset: selected, video: bodyFile, file: file,
                        context: model.results[.works]?.workTransferContext, folders: model.folders)
                } else {
                    result = TransferPlan.verifiedCompanion(asset: selected, role: role, file: file,
                        context: model.results[model.library]?.transferContext, folders: model.folders)
                }
                if result.isEmpty {
                    model.dragFailureReason = file.lastPathComponent + "：付属の対応が変わったか、読み取れません。再読み込みして確認してください。"
                }
                return result
            }, failure: { model.dragFailed = true }, click: { _ in
                model.revealDetailFile(asset, file: file, kind: .confirmed(role))
            }, contextMenu: { model.detailFileMenu(asset, file: file, kind: .confirmed(role)) })
        }
    }
}
