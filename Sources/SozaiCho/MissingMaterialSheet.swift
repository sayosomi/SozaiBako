import SozaiCore
import SwiftUI

@MainActor
final class MissingMaterialSession: ObservableObject {
    @Published var open = false
    @Published var confirming = false
    @Published var selected = Set<Int64>()
    @Published private(set) var items = [MissingMaterial]()
    @Published private(set) var skipped = [String]()
    @Published private(set) var working = false
    @Published private(set) var error: String?
    @Published private(set) var message: String?

    func refresh(_ model: LibraryModel) async {
        guard !working, let catalog = model.catalog else { return }
        working = true
        defer { working = false }
        selected = []
        items = []
        skipped = []
        error = nil
        message = nil
        do {
            let review = try await catalog.missingMaterials()
            items = review.items
            skipped = review.skippedFolders
        } catch { self.error = "確認できませんでした。フォルダの接続と台帳を確認してください。" }
    }

    func confirm(_ model: LibraryModel) async {
        let targets = items.filter { selected.contains($0.id) }
        guard !working, !targets.isEmpty else { return }
        working = true
        error = nil
        message = nil
        defer { working = false }
        do {
            try await model.unregisterMissingMaterials(targets)
            items.removeAll { selected.contains($0.id) }
            message = "\(targets.count) 件の登録を解除しました。"
        } catch {
            self.error = "登録を解除できませんでした。接続や原本を確認して「再確認」を押してください。"
            items = []
        }
        selected = []
    }
}

struct MissingMaterialSheet: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var session: MissingMaterialSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("原本が見つからない素材").font(.title2.bold())
                Spacer()
                Button("再確認") { Task { await session.refresh(model) } }
            }
            Text("移動や改名でも表示されます。Finder で削除したものだけを選んでください。")
            if !session.skipped.isEmpty {
                Label("未接続・読み取り不可のため対象外　" +
                      session.skipped.map { model.folders.displayName(for: $0) }.joined(separator: "、"),
                      systemImage: "externaldrive.badge.exclamationmark")
                    .foregroundStyle(.secondary).lineLimit(2).help(session.skipped.joined(separator: "\n"))
            }
            HStack {
                Text("\(session.items.count) 件中 \(session.selected.count) 件を選択").foregroundStyle(.secondary)
                Spacer()
                let all = session.selected.count == session.items.count
                Button(all && !session.items.isEmpty ? "選択をクリア" : "すべて選択") {
                    session.selected = all ? [] : Set(session.items.map(\.id))
                }.disabled(session.items.isEmpty)
            }
            List(session.items) { item in
                Toggle(isOn: Binding(get: { session.selected.contains(item.id) }, set: { enabled in
                    if enabled { session.selected.insert(item.id) } else { session.selected.remove(item.id) }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.file.lastPathComponent).fontWeight(.medium)
                        Text(item.file.deletingLastPathComponent().path).font(.callout).foregroundStyle(.secondary)
                    }
                }.toggleStyle(.checkbox).padding(.vertical, 3)
            }
            .overlay {
                if session.working { ProgressView("確認中…") }
                else if session.items.isEmpty {
                    Text(session.error ?? "確認できたフォルダに該当する素材はありません。")
                        .foregroundStyle(.secondary)
                }
            }
            if let message = session.message {
                Label(message, systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            HStack {
                Button("閉じる") { session.open = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("台帳から登録を解除…") { session.confirming = true }
                    .disabled(session.selected.isEmpty || model.busy)
            }
        }
        .padding(22).frame(width: 630, height: 480)
        .disabled(session.working)
        .interactiveDismissDisabled(session.working)
        .task { await session.refresh(model) }
        .alert("\(session.selected.count) 件の登録を台帳から解除しますか？", isPresented: $session.confirming) {
            Button("キャンセル", role: .cancel) {}
            Button("台帳から登録を解除", role: .destructive) { Task { await session.confirm(model) } }
        } message: {
            Text("ファイルは削除しません。使用履歴や作品との関連は残ります。同じ場所に同名のファイルが戻ると、再読み込みで以前の情報を引き継ぎます。")
        }
    }
}
