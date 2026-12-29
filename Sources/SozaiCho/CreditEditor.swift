import SozaiCore
import SwiftUI

@MainActor
private final class CreditForm: ObservableObject {
    @Published var text = ""
    @Published var original = ""
    @Published var generated = ""
    @Published var message = ""
    @Published var confirming = false
    @Published var available = false
    @Published var saving = false
}

struct CreditEditor: View {
    let check: PublicationCheck
    let versionName: String
    let catalog: Catalog
    let colors: Palette
    @StateObject private var form = CreditForm()
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let proposal = check.proposal
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("クレジット案").font(.title2.bold())
                Text(versionName + "  ·  " + check.platform.rawValue).lineLimit(1)
                Spacer()
                Button("再生成") { form.confirming = true }.disabled(!form.available)
            }
            if form.available && form.generated != proposal.text {
                Text("使用素材か表記文が変わっています。保存した文面を確認してください。")
                    .foregroundStyle(colors.warning)
            }
            TextEditor(text: $form.text).font(.body).accessibilityLabel("クレジットの文面")
                .padding(6).border(colors.border).frame(minHeight: 140)
                .disabled(!form.available)
            if !proposal.notes.isEmpty || check.platform == .niconico {
                ScrollView {
                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(proposal.notes, id: \.self) { note in Text(note).foregroundStyle(colors.warning) }
                        if check.platform == .niconico {
                            Text("親作品 ID 候補 \(proposal.parents.count) 件").bold()
                            ForEach(proposal.parents) { parent in
                                HStack {
                                    Text(parent.id).font(.body.monospaced())
                                    Text(parent.checked ? "条件確認済み" : "要確認").foregroundStyle(
                                        parent.checked ? colors.secondary : colors.warning)
                                    Spacer()
                                    Button("ID をコピー") { copy(parent.id) }
                                }
                                ForEach(parent.evidence, id: \.self) { evidence in
                                    Text(evidence).textSelection(.enabled).foregroundStyle(colors.secondary)
                                }
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 168).font(.callout)
            }
            if !form.message.isEmpty { Text(form.message).font(.callout) }
            HStack {
                Button(form.text == form.original ? "閉じる" : "編集を破棄") { dismiss() }
                Spacer()
                Button("文面をコピー") { copy(form.text) }
                    .disabled(!form.available || form.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("案を保存") { save() }.disabled(!form.available).buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 620, height: 488).buttonStyle(.automatic)
            .background(colors.base).foregroundStyle(colors.text)
            .interactiveDismissDisabled(form.saving || form.text != form.original).disabled(form.saving)
            .task {
                do {
                    let old = try await catalog.creditDraft(version: check.version, platform: check.platform)
                    form.text = old?.text ?? proposal.text
                    form.generated = old?.generated ?? proposal.text
                    form.original = form.text
                    form.available = true
                } catch { form.message = "保存した案を取得できませんでした。" }
            }
            .alert("編集中の文面を作り直しますか？", isPresented: $form.confirming) {
                Button("再生成") {
                    form.text = proposal.text
                    form.generated = proposal.text
                    form.message = "現在の使用素材から作り直しました。保存すると反映されます。"
                }
                Button("キャンセル", role: .cancel) {}
            }
    }

    private func copy(_ text: String) {
        form.message = CreditCopy.put(text, on: .general) ? "コピーしました" : "コピーできませんでした"
    }

    private func save() {
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                let draft = CreditDraft(text: form.text, generated: form.generated)
                try await catalog.saveDraft(draft, version: check.version, platform: check.platform)
                dismiss()
            } catch { form.message = "案を保存できませんでした。" }
        }
    }
}
