import SozaiCore
import SwiftUI

@MainActor
private final class PostForm: ObservableObject {
    @Published var list = [PostRecord]()
    @Published var date = ""
    @Published var url = ""
    @Published var actual = ""
    @Published var draft: CreditDraft?
    @Published var message = ""
    @Published var saving = false
    @Published var ready = false
}

struct PostEditor: View {
    let check: PublicationCheck
    let versionName: String
    let catalog: Catalog
    let colors: Palette
    @Environment(\.dismiss) private var dismiss
    @StateObject private var form = PostForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("投稿記録").font(.title2.bold())
                Text(versionName + "  ·  " + check.platform.rawValue).lineLimit(1)
                Spacer()
                Button("閉じる") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text("投稿済みの情報をこの Mac に記録します。外部には送信しません。").font(.callout)
            HStack {
                TextField("投稿日（2026-04-01）", text: $form.date).frame(width: 175)
                TextField("投稿したページの URL", text: $form.url)
            }
            HStack {
                Text("実際に使用した表記")
                Spacer()
                if let draft = form.draft {
                    Button("保存した案を入力") { form.actual = draft.text }.disabled(!form.actual.isEmpty)
                }
            }
            TextEditor(text: $form.actual).font(.body).accessibilityLabel("実際に使用した表記")
                .padding(6).border(colors.border).frame(height: 86)
            HStack {
                Text(check.needsReview ? "未確認の項目もそのまま記録します。" : "現在の確認結果も一緒に保存します。")
                    .foregroundStyle(check.needsReview ? colors.warning : colors.secondary)
                Spacer()
                Button("記録を追加") { save() }.buttonStyle(.borderedProminent).disabled(!form.ready)
            }
            if !form.message.isEmpty { Text(form.message).font(.callout) }
            Divider()
            Text("この投稿先の記録 \(form.list.count) 件").font(.headline)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(form.list) { entry in
                        DisclosureGroup(entry.date + "  ·  " + entry.url) { snapshot(entry) }
                    }
                }.padding(.trailing, 5)
            }
        }.padding(22).frame(width: 656, height: 536)
            .buttonStyle(.automatic).textFieldStyle(.roundedBorder)
            .background(colors.base).foregroundStyle(colors.text)
            .disabled(form.saving).interactiveDismissDisabled(form.saving)
            .task {
                do {
                    form.list = try await catalog.posts(version: check.version, platform: check.platform)
                    form.draft = try await catalog.creditDraft(version: check.version, platform: check.platform)
                    form.ready = true
                } catch { form.message = "投稿記録を読み込めませんでした。" }
            }
    }

    private func save() {
        guard !form.saving else { return }
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                let record = try await catalog.savePost(check, date: form.date, url: form.url, credits: form.actual)
                form.list.insert(record, at: 0)
                form.date = ""
                form.url = ""
                form.actual = ""
                form.message = "この Mac に記録しました。"
            } catch InfoError.source { form.message = "認証情報を含まない投稿ページの URL を入力してください。" }
            catch InfoError.date { form.message = "投稿日は 2026-04-01 の形式で入力してください。" }
            catch PostError.stale { form.message = "確認内容が変わっています。条件と版を見直してください。" }
            catch { form.message = "保存できませんでした。入力した内容は残っています。" }
        }
    }

    private func snapshot(_ entry: PostRecord) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(entry.workTitle + " · " + entry.versionName).bold()
            Text(entry.url).foregroundStyle(colors.blue)
            Text(entry.credits.isEmpty ? "表記なし" : entry.credits)
            Text("記録時点　" + entry.recorded.formatted()).foregroundStyle(colors.secondary)
            if let warning = entry.check.warning { Text(warning).foregroundStyle(colors.warning) }
            ForEach(entry.check.candidates) { source in
                Text("使用候補 · " + source.name).foregroundStyle(colors.warning)
            }
            ForEach(entry.check.items) { item in
                Text(item.source.name + " · " + (item.checked?.formatted() ?? "投稿先未確認")).bold()
                if let license = item.license {
                    Text(license.state.rawValue + "  " + license.date)
                    ForEach(license.clauses.indices, id: \.self) { index in
                        let rule = license.clauses[index]
                        Text([rule.role.rawValue, rule.name, "収益化 " + rule.commercial.rawValue,
                              "改変 " + rule.editing.rawValue, "表記 " + rule.credit.rawValue,
                              "親作品 " + rule.parent.rawValue, rule.workID].filter { !$0.isEmpty }.joined(separator: " · "))
                        Text([rule.wording, rule.url, rule.terms, rule.evidence].filter { !$0.isEmpty }.joined(separator: "\n"))
                    }
                }
            }
        }.textSelection(.enabled).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            .padding(10).background(colors.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}
