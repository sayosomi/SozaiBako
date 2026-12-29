import SozaiCore
import SwiftUI

struct LicenseTarget: Identifiable {
    let id = UUID()
    let title: String
    let ids: [Int64]
    let key: LicenseKey?
    let singleMaterial: Bool

    init(_ files: [Asset]) {
        singleMaterial = files.count == 1 && files.first?.library == .materials
        ids = files.map(\.id)
        title = files.count == 1 ? files[0].rowTitle : "\(files.count) 件の素材"
        key = ids.count == 1 ? ids.first.map(LicenseKey.asset) : nil
    }

    init(_ source: SourceUse, version: Int64) {
        singleMaterial = false
        ids = source.asset.map { [$0] } ?? []
        title = source.name
        key = source.licenseKey(version: version)
    }
}

@MainActor
private final class LicenseForm: ObservableObject {
    enum Mode: String { case individual = "個別", shared = "共通条件", create = "新規セット", link = "所属変更" }
    @Published var mode = Mode.individual
    @Published var record = LicenseRecord()
    @Published var selected: String?
    @Published var name = ""
    @Published var book: LicenseBook?
    @Published var error: String?
    @Published var saving = false
    @Published var confirmReset = false
    var drafts = [Mode: LicenseRecord]()
}

struct LicenseEditor: View {
    let catalog: Catalog
    let target: LicenseTarget
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = LicenseForm()
    @FocusState private var dateFocused: Bool

    private var group: String? {
        guard let first = target.ids.first, let name = form.book?.memberships[first],
              target.ids.allSatisfy({ form.book?.memberships[$0] == name }) else { return nil }
        return name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("利用条件").font(.title2.bold())
                Text(target.title).lineLimit(1).truncationMode(.middle)
                Spacer()
                if let group { Label(group, systemImage: "folder").lineLimit(1) }
            }
            if let book = form.book {
                if !target.ids.isEmpty {
                    Picker("記録先", selection: $form.mode) {
                        if target.key != nil { Text("個別").tag(LicenseForm.Mode.individual) }
                        if group != nil { Text("共通条件").tag(LicenseForm.Mode.shared) }
                        Text("新規セット").tag(LicenseForm.Mode.create)
                        Text("所属変更").tag(LicenseForm.Mode.link)
                    }.pickerStyle(.segmented).labelsHidden()
                        .onChange(of: form.mode) { old, new in
                            form.drafts[old] = form.record
                            form.record = form.drafts[new] ?? LicenseRecord()
                            form.error = nil
                        }
                }
                if form.mode == .link {
                    Picker("配布セット", selection: $form.selected) {
                        Text("セットから外す").tag(nil as String?)
                        ForEach(book.groups, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Text("選択中の素材の所属を変更します。個別の条件があれば、引き続き優先します。")
                    Spacer()
                } else {
                    if form.mode == .create {
                        TextField("配布セット名", text: $form.name)
                        Text("選択中の素材をこのセットに移します。個別の条件がある素材は個別を優先します。").font(.callout)
                    }
                    if form.mode == .shared, let group {
                        Text("セットの \(book.memberships.values.filter { $0 == group }.count) 件に共通の条件です。個別の例外は残ります。")
                    }
                    if form.mode == .individual, let key = target.key, group != nil {
                        if book.record(key) != nil {
                            Button("個別の条件を削除して共通に戻す…") { form.confirmReset = true }
                        } else {
                            Text("共通条件を表示中。ここで保存すると、この素材だけの条件になります。").font(.callout)
                        }
                    }
                    HStack {
                        Text(form.record.state.rawValue)
                        TextField("確認日（2026-04-01）", text: $form.record.date).frame(width: 180)
                            .focused($dateFocused)
                            .onAppear { if target.singleMaterial { dateFocused = true } }
                        Button("今日") {
                            let formatter = DateFormatter()
                            formatter.locale = Locale(identifier: "en_US_POSIX")
                            formatter.dateFormat = "yyyy-MM-dd"
                            form.record.date = formatter.string(from: Date())
                        }
                        Spacer()
                        Button("条件を追加") { form.record.clauses.append(LicenseClause()) }
                    }
                    ScrollView {
                        VStack(spacing: 14) {
                            ForEach(form.record.clauses.indices, id: \.self) { i in
                                ClauseEditor(clause: $form.record.clauses[i], multiple: form.record.clauses.count > 1) {
                                    form.record.clauses.remove(at: i)
                                }
                            }
                        }.padding(.trailing, 4)
                    }
                }
            } else if form.error == nil { ProgressView() }
            if let error = form.error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if form.book != nil {
                    if target.singleMaterial, form.mode == .individual {
                        Button("保存") { save() }.keyboardShortcut(.return, modifiers: .command)
                    } else {
                        Button(form.mode == .link ? "所属を変更" : "保存") { save() }
                    }
                    if form.mode != .link {
                        Button("確認済みにして保存") { save(confirm: true) }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }.padding(22).frame(width: 648, height: 566).buttonStyle(.automatic).textFieldStyle(.roundedBorder)
            .disabled(form.saving).interactiveDismissDisabled(form.saving)
            .alert("この素材の個別条件を削除しますか？", isPresented: $form.confirmReset) {
                Button("共通に戻す", role: .destructive) { save(reset: true) }
                Button("キャンセル", role: .cancel) {}
            }
            .task {
                do {
                    let book = try await catalog.licenses()
                    form.book = book
                    form.selected = group
                    if let group { form.drafts[.shared] = book.record(.group(group)) }
                    if let key = target.key {
                        form.record = book.effective(key) ?? LicenseRecord()
                        form.drafts[.individual] = form.record
                    } else {
                        form.mode = group == nil ? .create : .shared
                        form.record = form.drafts[form.mode] ?? LicenseRecord()
                    }
                } catch { form.error = "利用条件を取得できませんでした。" }
            }
    }

    private func save(confirm: Bool = false, reset: Bool = false) {
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                if reset, let id = target.ids.first { try await catalog.useGroupLicense(id) }
                else if form.mode == .link { try await catalog.assignSet(target.ids, name: form.selected) }
                else {
                    let key: LicenseKey?
                    switch form.mode {
                    case .individual: key = target.key
                    case .shared: key = group.map(LicenseKey.group)
                    case .create: key = .group(form.name.trimmingCharacters(in: .whitespacesAndNewlines))
                    case .link: key = nil
                    }
                    guard let key else { throw LicenseError.invalidSet }
                    try await catalog.saveLicense(form.record, for: key, confirming: confirm,
                                                  newMembers: form.mode == .create ? target.ids : nil)
                }
                dismiss()
                saved()
            } catch LicenseError.incomplete {
                form.error = "確認日と各条件の根拠を記入し、未確認の欄を選んでください。条件付きの場合は条件も記入してください。"
            } catch LicenseError.duplicateSet { form.error = "同名のセットがあります。所属変更から選べます。" }
            catch LicenseError.invalidSet { form.error = "セット名を指定してください。" }
            catch InfoError.source { form.error = "認証情報を含まない規約ページの URL を入力してください。" }
            catch InfoError.date { form.error = "確認日は 2026-04-01 の形式で入力してください。" }
            catch { form.error = "利用条件を保存できませんでした。" }
        }
    }
}

private struct ClauseEditor: View {
    @Binding var clause: LicenseClause
    let multiple: Bool
    let remove: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("対象", selection: $clause.role) {
                    ForEach(LicenseRole.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.frame(width: 202)
                TextField("作者・話者・対象名など", text: $clause.name)
                if multiple { Button("外す", action: remove) }
            }
            TextField("規約 URL", text: $clause.url)
            TextField("規約や README の控え（テキスト）", text: $clause.evidence, axis: .vertical).lineLimit(2...6)
            Grid(horizontalSpacing: 20, verticalSpacing: 10) {
                GridRow {
                    Picker("収益化", selection: $clause.commercial) { permissions }
                    Picker("改変", selection: $clause.editing) { permissions }
                }
                GridRow {
                    Picker("表記", selection: $clause.credit) { obligations }
                    Picker("親作品登録", selection: $clause.parent) { obligations }
                }
            }
            TextField("クレジット表記文", text: $clause.wording)
            TextField("配布元の作品 ID", text: $clause.workID)
            TextField("対象の用途・条件・判断の根拠", text: $clause.terms, axis: .vertical).lineLimit(2...5)
        }.padding(14).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
    }
    private var permissions: some View {
        ForEach(Permission.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }
    private var obligations: some View {
        ForEach(Obligation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
    }
}
