import SozaiCore
import SwiftUI

@MainActor
private final class ReviewForm: ObservableObject {
    @Published var selected = Set<Int64>()
    @Published var editor: InfoSession?
    @Published var credits = false
    @Published var posts = false
    @Published var error: String?
    @Published var saving = false
}

struct PublicationEditor: View {
    @ObservedObject var model: LibraryModel
    let version: WorkVersion
    let colors: Palette
    @StateObject private var form = ReviewForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("投稿先", selection: $model.destination) {
                ForEach(Platform.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden()
            if let check = version.checks[model.destination] {
                checklist(check)
            }
            if let error = form.error { Text(error).foregroundStyle(colors.warning) }
        }
        .onChange(of: version.id) { _, _ in form.selected = []; form.error = nil }
        .onChange(of: model.destination) { _, _ in form.selected = []; form.error = nil }
        .onChange(of: version.checks[model.destination]) { _, check in
            form.selected.formIntersection(editableIDs(check))
        }
        .sheet(isPresented: $form.posts) {
            if let check = version.checks[model.destination], let catalog = model.catalog {
                PostEditor(check: check, versionName: version.name, catalog: catalog, colors: colors)
            }
        }
        .sheet(isPresented: $form.credits) {
            if let check = version.checks[model.destination], let catalog = model.catalog {
                CreditEditor(check: check, versionName: version.name, catalog: catalog, colors: colors)
            }
        }
        .sheet(item: $form.editor) { session in
            InfoEditor(session: session, model: model, onClose: { form.editor = nil })
        }
    }

    private func editableIDs(_ check: PublicationCheck?) -> Set<Int64> {
        Set(check?.items.filter { $0.posting != nil && $0.source.reason == nil }.compactMap(\.source.asset) ?? [])
    }

    @ViewBuilder
    private func checklist(_ check: PublicationCheck) -> some View {
        HStack {
            Text("使用素材 \(check.items.count) 件・候補 \(check.candidates.count) 件").font(.headline)
            Spacer()
            Button("クレジット案") { form.credits = true }
            Button("投稿記録") { form.posts = true }
        }
        if check.platform == .niconico {
            let proposal = check.postingCopy
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("親作品登録用ID").bold()
                    Spacer()
                    Button("IDをコピー") { copy(check, ids: true) }
                        .disabled(proposal.ids.isEmpty || check.postingBlocked != nil || form.saving || model.busy)
                }
                ScrollView { Text(proposal.ids.isEmpty ? "登録なし" : proposal.ids)
                    .font(.body.monospaced()).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    .frame(maxHeight: 48)
                HStack {
                    Text("クレジット表記").bold()
                    Spacer()
                    Button("表記をコピー") { copy(check, ids: false) }
                        .disabled(proposal.credits.isEmpty || check.postingBlocked != nil || form.saving || model.busy)
                }
                ScrollView { Text(proposal.credits.isEmpty ? "表記なし" : proposal.credits)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 60)
            }.padding(8).background(colors.surface, in: RoundedRectangle(cornerRadius: 9))
        }
        if let blocked = check.postingBlocked { Text(blocked).font(.callout).foregroundStyle(colors.warning) }
        HStack {
            Text("\(form.selected.count) 件を選択").font(.callout)
            Button("全選択") { form.selected = editableIDs(check) }.disabled(editableIDs(check).isEmpty)
            Button("全解除") { form.selected = [] }.disabled(form.selected.isEmpty)
            Spacer()
            Button("素材情報を編集…") { edit(check) }.disabled(form.selected.isEmpty || check.postingBlocked != nil || form.saving || model.busy)
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if let warning = check.warning { Text(warning).foregroundStyle(colors.warning) }
                if !check.candidates.isEmpty || check.warning != nil {
                    Button("使用素材を確認する") { model.reviewing = false }
                }
                ForEach(check.candidates) { source in
                    Label(source.name + " · " + (source.reason ?? "要確認"), systemImage: "questionmark.circle")
                        .font(.callout).lineLimit(2).foregroundStyle(colors.warning)
                }
                ForEach(check.items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            if let id = item.source.asset, editableIDs(check).contains(id) {
                                Toggle(isOn: Binding(get: { form.selected.contains(id) }, set: { value in
                                    if value { form.selected.insert(id) } else { form.selected.remove(id) }
                                })) { Text(item.source.name).bold().lineLimit(1) }.toggleStyle(.checkbox)
                            } else {
                                Text(item.source.name).bold().lineLimit(1)
                            }
                            Spacer()
                            if item.state == .checked {
                                Button(item.checked == nil ? "この投稿先で確認" : "確認を取り消す") {
                                    mark(item, check: check)
                                }.disabled(form.saving || model.busy || (item.checked == nil && check.warning != nil))
                            }
                        }.help(item.source.path ?? "")
                        if let posting = item.posting {
                            Text("ID: " + (posting.ids.isEmpty ? "なし" : posting.ids.joined(separator: " ")))
                                .font(.callout).foregroundStyle(colors.secondary)
                            if posting.required {
                                Text(posting.exportWordings.isEmpty ? "表記文が未入力" : posting.exportWordings.joined(separator: "\n"))
                                    .font(.callout).textSelection(.enabled)
                            } else { Text("クレジット表記不要").font(.callout).foregroundStyle(colors.secondary) }
                        }
                        if let license = item.license {
                            Text("旧利用条件の記録 · " + license.state.rawValue).font(.caption).foregroundStyle(colors.secondary)
                        }
                    }.padding(10).background(colors.surface, in: RoundedRectangle(cornerRadius: 9))
                }
            }.padding(.trailing, 6)
        }
    }

    private func stillCurrent(_ check: PublicationCheck) -> Bool {
        guard model.destination == check.platform, let work = model.historyWork,
              let item = model.items.first(where: { $0.id == work }) else { return false }
        return model.version(for: item)?.checks[check.platform] == check
    }

    private func copy(_ check: PublicationCheck, ids: Bool) {
        guard let catalog = model.catalog, !form.saving, !model.busy else { return }
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                let current = try await catalog.currentPostingCopy(check)
                guard stillCurrent(check) else { throw PostError.stale }
                form.error = CreditCopy.put(ids ? current.ids : current.credits, on: .general) ? nil : "コピーする本文がありません。"
            } catch { form.error = "内容が変わりました。最新の版を確認してください。"; await model.reload() }
        }
    }

    private func edit(_ check: PublicationCheck) {
        guard let catalog = model.catalog, !form.saving, !model.busy else { return }
        let selected = form.selected
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                let assets = try await catalog.postingEditAssets(check, ids: selected)
                guard stillCurrent(check), selected == form.selected else { throw PostError.stale }
                form.editor = InfoSession(assets, focus: .title, focusPosting: true, publication: check)
                form.error = nil
            } catch { form.error = "素材の選択または版が変わりました。再確認してください。"; await model.reload() }
        }
    }

    private func mark(_ item: PublicationItem, check: PublicationCheck) {
        guard let catalog = model.catalog, !form.saving else { return }
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                try await catalog.review(check, item: item, checked: item.checked == nil)
                form.error = nil
            } catch { form.error = "内容が変わりました。条件と版をもう一度確認してください。" }
            await model.reload()
        }
    }
}
