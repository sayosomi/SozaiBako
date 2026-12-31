import SozaiCore
import SwiftUI

struct FolderSetup: View {
    @ObservedObject var model: LibraryModel
    @StateObject private var backup = BackupSession()
    @StateObject private var missing = MissingMaterialSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("素材のある場所").font(.title.bold())
                Spacer()
                Button("原本が見つからない素材…") { missing.open = true }
                    .disabled(model.draft != model.folders || model.folders.materialPaths.isEmpty || model.catalog == nil)
                Button { model.chooseRoot(.materials) } label: {
                    Label("フォルダを追加…", systemImage: "plus")
                }
            }
            Text("複数の場所をそのまま読み込みます。外から追加した素材だけを「コピー先」に保存します。入れ子は一番深い登録先を優先します。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(spacing: 0) {
                        if model.draft.materialPaths.isEmpty {
                            Text("フォルダを追加すると、画像・音声・動画などをまとめて検索できます。")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding()
                        }
                        ForEach(model.draft.materialPaths, id: \.self) { path in
                            if path != model.draft.materialPaths.first { Divider() }
                            materialRow(path)
                        }
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 12))
                    Text("撮影・作品用のフォルダ").font(.headline)
                    VStack(spacing: 0) {
                        ForEach([FolderRoot.footage, .photos, .works], id: \.self) { root in
                            folderRow(root)
                            if root != .works { Divider() }
                        }
                    }
                    .background(.background, in: RoundedRectangle(cornerRadius: 12))
                }
            }.frame(minHeight: 248, idealHeight: 365)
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
                .disabled(model.catalog == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 620, idealWidth: 760, maxWidth: 830, minHeight: 460)
        .disabled(model.busy || backup.busy)
        .sheet(isPresented: $missing.open) {
            MissingMaterialSheet(model: model, session: missing)
        }
        .interactiveDismissDisabled(model.busy || backup.busy || model.draft != model.folders)
    }

    private func materialRow(_ path: String) -> some View {
        DisclosureGroup {
            MaterialRuleFields(rules: $model.draft[material: path])
                .padding(.top, 10).padding(.leading, 22)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "folder").font(.title2)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(model.draft.displayName(for: path)).font(.headline).lineLimit(1)
                        Text(status(.materials, path: path)).foregroundStyle(.secondary).font(.callout)
                    }
                    Text(path).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(path)
                }
                Spacer()
                if model.draft.paths[.materials] == path {
                    Label("コピー先", systemImage: "tray.and.arrow.down").font(.callout).foregroundStyle(.tint)
                }
                Menu {
                    Button("コピー先にする") { model.draft.setDestination(path) }
                        .disabled(model.draft.paths[.materials] == path)
                    Button("登録を解除") { model.draft.removeMaterial(path) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(model.draft.displayName(for: path) + "の操作")
            }
        }.padding(14)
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

    private func status(_ root: FolderRoot, path: String? = nil) -> String {
        if model.draft != model.folders { return "" }
        guard let result = model.results[root.library] else { return "" }
        let count = result.items.filter { path == nil ? FolderRoot.of($0) == root : $0.materialFolder == path }.count
        switch path.flatMap({ result.materialStates[$0] }) ?? result.state(for: root) {
        case .ready: return "\(count) 件"
        case .unconfigured: return ""
        case .unavailable: return "未接続または場所が不明（台帳 \(count) 件）"
        case .unreadable: return "読み取り不可（台帳 \(count) 件）"
        }
    }
}

private struct MaterialRuleFields: View {
    @Binding var rules: MaterialRules

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 9) {
            GridRow {
                Text("表示名")
                TextField("フォルダ名を使用", text: $rules.name)
            }
            GridRow {
                Text("共通タグ")
                VStack(alignment: .leading) {
                    TextField("空白区切り（任意）", text: $rules.commonTags)
                    if TagText.input(rules.commonTags) == nil {
                        Text("タグの引用符と区切りを確認してください。").foregroundStyle(.red)
                    }
                }
            }
            GridRow {
                Text("自動タグ付け")
                VStack(alignment: .leading) {
                    Toggle("直下のフォルダ名をタグにする", isOn: $rules.tagFirstFolder)
                    Toggle("共通のファイル名ルールを使う", isOn: $rules.useFilenameRules)
                    Text("新規登録時に追加。既存の素材は「自動タグ付け」で確認して適用できます。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            GridRow {
                Text("対象拡張子")
                TextField("空欄ですべての対応形式　例　wav png mov", text: $rules.extensions)
            }
            GridRow {
                Text("除外")
                TextField("名前・拡張子を空白区切りで指定　例　backup *.tmp", text: $rules.exclusions)
            }
        }
    }
}
