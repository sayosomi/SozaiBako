import SozaiCore
import SwiftUI

extension AssetField {
    var label: String {
        switch self {
        case .title: "表示名"
        case .tags: "タグ"
        case .author: "作者・配布者"
        case .source: "配布元 URL"
        case .acquired: "入手日"
        case .note: "メモ"
        }
    }

    var hint: String {
        switch self {
        case .title: "空欄ならファイル名を使います"
        case .tags: "BGM 静か 春"
        case .source: "https://…"
        case .acquired: "年-月-日（例 2026-04-01）"
        default: "任意"
        }
    }
}

@MainActor
final class InfoSession: ObservableObject, Identifiable {
    let assets: [Asset]
    @Published var draft: InfoDraft
    @Published var replace = true
    @Published var posting = PostingPatch()
    @Published var blanks = [AssetField: String]()
    @Published var recent: [SourcePair] = []

    var invalidTags: Bool { (assets.count <= 1 || replace) && draft.invalidTags }

    var changes: [AssetChange] {
        let fill = assets.count > 1 && !replace
        return InfoAssist.changes(assets, fields: fill ? blanks : draft.changes, filling: fill)
    }
    var postingChanges: [PostingChange] {
        posting.isEmpty ? [] : assets.map { PostingChange(asset: $0, patch: posting) }
    }
    @Published var error: String?
    @Published var saving = false
    let heading: String
    let shoot: Bool

    let focus: AssetField?
    let focusPosting: Bool
    let publication: PublicationCheck?
    let materialGroupClaims: MaterialGroupClaims?

    init(_ assets: [Asset], focus: AssetField, focusPosting: Bool = false, publication: PublicationCheck? = nil, materialGroupClaims: MaterialGroupClaims? = nil) {
        self.assets = assets
        self.focusPosting = focusPosting
        self.publication = publication
        self.materialGroupClaims = materialGroupClaims
        draft = InfoDraft(assets)
        shoot = assets.allSatisfy { $0.library == .footage }
        self.focus = assets.count == 1 ? (shoot ? .note : focus) : nil
        heading = assets.count == 1 ? assets[0].file.lastPathComponent : "\(assets.count) 件の素材を一括編集"
    }
}

struct InfoEditor: View {
    @ObservedObject var session: InfoSession
    @ObservedObject var model: LibraryModel
    @FocusState private var focused: AssetField?
    @FocusState private var postingFocused: Bool
    var onClose: (() -> Void)? = nil
    private var bulk: Bool { session.draft.ids.count > 1 }

    private var canSave: Bool { !model.busy && !session.saving && !session.invalidTags && (!session.changes.isEmpty || !session.postingChanges.isEmpty) }

    private func save() {
        guard canSave else { return }
        Task { await model.saveInfo(session, onClose: onClose) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.heading).font(.title2.bold()).lineLimit(1).truncationMode(.middle)
            if bulk {
                Picker("一括編集", selection: $session.replace) {
                    Text("空欄を補完・メモを追記").tag(false)
                    Text("指定した項目を上書き").tag(true)
                }.pickerStyle(.segmented).labelsHidden()
            }
            if bulk && session.replace {
                Text("チェックした項目をすべて同じ内容に置き換えます。空欄は消去になります。")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach([AssetField.title, .tags, .author, .source, .acquired], id: \.self) { row($0) }
                PostingFields(patch: $session.posting, assets: session.assets, focused: $postingFocused)
                row(.note)
            } else {
                InfoFields(values: bulk ? $session.blanks : $session.draft.fields, posting: $session.posting, postingFocus: $postingFocused, recent: session.recent,
                           assets: session.assets, filling: bulk, focused: $focused)
            }
            if session.invalidTags { Text("タグの引用符と区切り文字を確認してください。").foregroundStyle(.red) }
            if let error = session.error { Text(error).foregroundStyle(.red) }
            HStack {
                if bulk { Text("\(Set(session.changes.map { $0.asset.id } + session.postingChanges.map { $0.asset.id }).count) 件を変更").foregroundStyle(.secondary) }
                Spacer()
                Button("キャンセル") { if let onClose { onClose() } else { model.info = nil } }.keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
        }
        .onAppear { if session.focusPosting { postingFocused = true } else { focused = session.focus } }
        .task {
            if !session.shoot, let catalog = model.catalog {
                if session.publication != nil {
                    if let materials = try? await catalog.assets(in: .materials) {
                        session.recent = (try? await catalog.recentSources(in: materials)) ?? []
                    }
                } else { session.recent = (try? await catalog.recentSources(in: model.items)) ?? [] }
            }
        }
        .onKeyPress(keys: [.return], phases: .down) { press in
            guard !session.shoot, press.modifiers == .command else { return .ignored }
            save()
            return .handled
        }
        .disabled(session.saving).interactiveDismissDisabled(session.saving)
        .padding(24).frame(width: 508).buttonStyle(.automatic)
    }

    private func row(_ key: AssetField) -> some View {
        let enabled = Binding(get: { session.draft.enabled.contains(key) }, set: { value in
            if value { session.draft.enabled.insert(key) } else { session.draft.enabled.remove(key) }
        })
        let content = Binding(get: { session.draft.fields[key] ?? "" },
                              set: { session.draft.fields[key] = $0 })
        let mixed = session.draft.mixed.contains(key)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group {
                if bulk { Toggle(key.label, isOn: enabled).toggleStyle(.checkbox) }
                else { Text(key.label) }
            }.frame(width: 108, alignment: .leading)
            TextField(mixed && !enabled.wrappedValue ? "内容はそれぞれ異なります" : key.hint,
                      text: content, axis: key == .note ? .vertical : .horizontal)
                .lineLimit(key == .note ? 3...5 : 1...1)
                .textFieldStyle(.roundedBorder).accessibilityLabel(key.label)
                .disabled(bulk && !enabled.wrappedValue)
        }
    }
}
