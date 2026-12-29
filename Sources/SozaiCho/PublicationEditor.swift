import SozaiCore
import SwiftUI

@MainActor
private final class ReviewForm: ObservableObject {
    @Published var target: LicenseTarget?
    @Published var all = false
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
        .sheet(item: $form.target) { target in
            if let catalog = model.catalog {
                LicenseEditor(catalog: catalog, target: target) { Task { await model.reload() } }
            }
        }
    }

    @ViewBuilder
    private func checklist(_ check: PublicationCheck) -> some View {
        HStack {
            Text("使用候補 \(check.candidates.count) 件　条件の確認待ち \(check.outstanding.count) 件")
                .font(.headline)
            Spacer()
            Toggle("確認済みも表示", isOn: $form.all)
            Button("クレジット案") { form.credits = true }
            Button("投稿記録") { form.posts = true }
        }
        Text("この版と投稿先で条件を確認した記録です。公開の可否はご自身で判断してください。")
            .font(.callout).foregroundStyle(colors.secondary)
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
                if !check.needsReview { Label("未確認の項目はありません", systemImage: "checkmark.circle") }
                ForEach(form.all ? check.items : check.outstanding) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.source.name).bold().lineLimit(1).help(item.source.path ?? "")
                            Spacer()
                            Button("利用条件 · " + item.state.rawValue) {
                                form.target = LicenseTarget(item.source, version: version.id)
                            }
                            if item.state == .checked {
                                Button(item.checked == nil ? "この投稿先で確認" : "確認を取り消す") {
                                    mark(item, check: check)
                                }.disabled(form.saving || model.busy || (item.checked == nil && check.warning != nil))
                            }
                        }
                        if let license = item.license {
                            ForEach(license.clauses.indices, id: \.self) { index in
                                let rule = license.clauses[index]
                                Text(rule.role.rawValue + "  " + rule.name + "   収益化 " + rule.commercial.rawValue
                                     + "   改変 " + rule.editing.rawValue + "   表記 " + rule.credit.rawValue
                                     + (check.platform == .niconico ? "   親作品 " + rule.parent.rawValue : ""))
                                    .font(.callout)
                                    .foregroundStyle(rule.commercial == .prohibited || rule.editing == .prohibited
                                                     ? colors.warning : colors.secondary)
                                if !rule.terms.isEmpty { Text(rule.terms).font(.callout).textSelection(.enabled) }
                            }
                        }
                    }.padding(10).background(colors.surface, in: RoundedRectangle(cornerRadius: 9))
                }
            }.padding(.trailing, 6)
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
