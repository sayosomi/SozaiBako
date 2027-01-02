import SozaiCore
import SwiftUI

@MainActor
final class MaterialGroupSession: ObservableObject, Identifiable {
    enum Mode: Equatable { case create, add, edit }
    let mode: Mode
    let selected: [Asset]
    let destinations: [MaterialGroupSnapshot]
    let expected: MaterialGroupSnapshot?
    @Published var destination: UUID?
    @Published var name = ""
    @Published var representative: Int64?
    @Published var removing = Set<Int64>()
    @Published var saving = false
    @Published var error: String?
    @Published var folderPlan: MaterialGroupFolderPlan?

    init(create selected: [Asset]) {
        mode = .create; self.selected = selected; destinations = []; expected = nil
        representative = selected.first?.id
    }
    init(add selected: [Asset], destinations: [MaterialGroupSnapshot]) {
        mode = .add; self.selected = selected; self.destinations = destinations; expected = nil
        destination = destinations.first?.id
    }
    init(edit group: MaterialGroupSnapshot, removing: Set<Int64> = []) {
        mode = .edit; selected = []; destinations = []; expected = group
        name = group.record.name; representative = group.record.representative; self.removing = removing
    }
    var title: String {
        switch mode { case .create: "素材をグループ化"; case .add: "既存のグループに追加"; case .edit: "素材グループを編集" }
    }
    var remaining: [Int64] { expected?.record.members.filter { !removing.contains($0) } ?? selected.map(\.id) }
    var previous: MaterialGroupSnapshot? { expected ?? destinations.first { $0.record.id == destination } }
    var folderName: String {
        (mode == .add ? previous?.record.name ?? "" : name).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    var folderMembers: [Asset] {
        (previous?.members ?? []).filter { !removing.contains($0.id) } + selected
    }
    var needsFolder: Bool {
        guard !folderName.isEmpty, mode == .add || remaining.count >= 2 else { return false }
        guard let first = folderMembers.first else { return false }
        let parent = first.file.deletingLastPathComponent()
        return parent.path == first.materialFolder || parent.lastPathComponent != folderName ||
            folderMembers.contains { $0.file.deletingLastPathComponent() != parent }
    }

    func prepareFolder(using catalog: Catalog) async throws -> MaterialGroupFolderPlan {
        let members = folderMembers
        guard members.count == (previous?.record.members.count ?? 0) - removing.count + selected.count,
              let first = members.first else { throw GroupFolderError.changed }
        let chosen = mode == .add ? previous?.record.representative : representative
        let id = chosen.flatMap { removing.contains($0) ? nil : $0 } ?? first.id
        return try await catalog.prepareGroupFolder(members, representative: id, name: folderName,
                                                    existing: previous?.record)
    }
    var canSave: Bool {
        switch mode {
        case .create: return selected.count >= 2 && representative != nil
        case .add: return destination != nil && !selected.isEmpty
        case .edit: return expected != nil
        }
    }
}

private extension MaterialGroupSnapshot {
    var id: UUID { record.id }
    func label(_ member: Int64) -> String {
        let title = members.first { $0.id == member }?.rowTitle ?? "別の保管先の素材"
        if hidden.contains(member) { return title + " · 復元待ち／対象外" }
        if unavailable.contains(member) { return title + " · 原本不在" }
        return title
    }
}

struct MaterialGroupEditor: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var session: MaterialGroupSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let plan = session.folderPlan {
                confirmation(plan)
            } else {
                editor
            }
            if let error = session.error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if session.saving { ProgressView().controlSize(.small) }
        }.padding(22).frame(width: 460).buttonStyle(.automatic)
            .disabled(session.saving).interactiveDismissDisabled(session.saving)
    }

    @ViewBuilder
    private var editor: some View {
        Text(session.title).font(.title2.bold())
        Text("名前を付けると、同じ名前のフォルダに原本と付属をまとめます。グループから外してもファイルはその場所に残ります。")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if session.mode == .add {
            Picker("追加先", selection: $session.destination) {
                ForEach(session.destinations, id: \.record.id) { group in
                    Text(group.title + " · \(group.record.members.count) 件").tag(Optional(group.record.id))
                }
            }
            Text("追加する素材 \(session.selected.count) 件")
            ScrollView { ForEach(session.selected) { Text($0.rowTitle).frame(maxWidth: .infinity, alignment: .leading) } }.frame(maxHeight: 140)
        } else {
            TextField("グループ名（任意）", text: $session.name)
            Picker("代表素材", selection: $session.representative) {
                if let group = session.expected {
                    if session.representative == nil || session.removing.contains(group.record.representative) {
                        Text("残りから自動選出").tag(nil as Int64?)
                    }
                    ForEach(group.record.members, id: \.self) { id in
                        Text(group.label(id)).tag(Optional(id))
                    }
                } else {
                    ForEach(session.selected) { item in Text(item.rowTitle).tag(Optional(item.id)) }
                }
            }
            if let group = session.expected {
                Text("所属 \(group.record.members.count) 件 · 外す \(session.removing.count) 件").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(group.record.members, id: \.self) { id in
                            Toggle(isOn: Binding(get: { session.removing.contains(id) }, set: { value in
                                if value { session.removing.insert(id) } else { session.removing.remove(id) }
                                if session.representative == id && value { session.representative = nil }
                            })) { Text(group.label(id)).lineLimit(2) }.toggleStyle(.checkbox)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 230)
                if session.remaining.count < 2 { Text("残り1件以下になるためグループを解除します。").foregroundStyle(.secondary) }
            }
        }
        if session.needsFolder && session.mode != .create {
            Button("原本を移動せず一覧だけ保存") { Task { await model.saveMaterialGroup(session, listOnly: true) } }
                .disabled(!session.canSave || model.busy)
        }
        HStack {
            if session.mode == .edit {
                Button("グループ全体を解除", role: .destructive) { Task { await model.saveMaterialGroup(session, dissolve: true) } }
            }
            Spacer()
            Button("キャンセル") { model.materialGroupSession = nil }.keyboardShortcut(.cancelAction)
            Button(session.needsFolder ? "移動先を確認…" : "保存") { Task { await model.saveMaterialGroup(session) } }
                .keyboardShortcut(.defaultAction).disabled(!session.canSave || model.busy)
        }
    }

    @ViewBuilder
    private func confirmation(_ plan: MaterialGroupFolderPlan) -> some View {
        Text("「\(plan.group.name)」に移動").font(.title2.bold()).lineLimit(2)
        Label(plan.directory.path, systemImage: "folder").textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
        Text("移動するファイル \(plan.sources.count) 件（付属を含む）").font(.headline)
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(plan.sources, id: \.path) { source in
                    Text(source.path).lineLimit(1).truncationMode(.middle).help(source.path)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(maxHeight: 150)
        if plan.usedInWorks > 0 {
            Text("使用履歴のある作品の版が \(plan.usedInWorks) 件あります。").foregroundStyle(.orange)
        }
        Text("外部の編集ソフトで再リンクが必要になる場合があります。原本の移動は ⌘Z で取り消せません。")
            .font(.callout).fixedSize(horizontal: false, vertical: true)
        HStack {
            Button("戻る") { session.folderPlan = nil }.keyboardShortcut(.cancelAction)
            Spacer()
            Button("移動して保存") { Task { await model.confirmGroupFolder(session, plan: plan) } }
                .disabled(model.busy)
        }
    }
}
