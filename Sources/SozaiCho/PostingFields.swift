import SozaiCore
import SwiftUI

/// 未変更は nil のまま。混在や旧複数値を表示し、入力・明示解除した項目だけ渡す。
struct PostingFields: View {
    @Binding var patch: PostingPatch
    let assets: [Asset]
    var focused: FocusState<Bool>.Binding? = nil

    private var draft: PostingDraft { PostingDraft(items: assets.map(\.posting), patch: patch) }
    private var idText: Binding<String> {
        Binding(get: { draft.idText }, set: { patch.id = $0 })
    }
    private var wordingText: Binding<String> {
        Binding(get: { draft.wordingText }, set: { patch.wording = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                Text("ニコニコ作品ID").frame(width: 108, alignment: .leading)
                if let focused {
                    TextField(draft.idMixed && patch.id == nil ? "混在・旧複数ID" : "sm00000001", text: idText)
                        .focused(focused).textFieldStyle(.roundedBorder)
                } else {
                    TextField(draft.idMixed && patch.id == nil ? "混在・旧複数ID" : "sm00000001", text: idText)
                        .textFieldStyle(.roundedBorder)
                }
                if draft.idMixed && patch.id == nil { Button("空欄にする") { patch.id = "" } }
            }
            if draft.idMixed && patch.id == nil {
                Text("現在のID: " + Array(Set(draft.items.flatMap(\.ids))).sorted().joined(separator: " "))
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack {
                Text("クレジット表記").frame(width: 108, alignment: .leading)
                ForEach([false, true], id: \.self) { required in
                    CreditRequirementButton(required: required, selected: draft.requiredChoice == required) {
                        var next = draft
                        next.chooseRequired(required)
                        patch = next.patch
                    }
                }
                if draft.requiredChoice == nil { Text(draft.requirementMixed ? "混在（未変更）" : "未登録（未変更）").font(.caption).foregroundStyle(.secondary) }
            }
            if draft.showWording {
                HStack {
                    Text("表記文").frame(width: 108, alignment: .leading)
                    TextField(draft.wordingMixed && patch.wording == nil ? "混在・旧複数文面" : "表記文", text: wordingText, axis: .vertical)
                        .lineLimit(2...4).textFieldStyle(.roundedBorder)
                    if draft.wordingMixed && patch.wording == nil { Button("空欄にする") { patch.wording = "" } }
                }
                if draft.wordingMixed && patch.wording == nil {
                    Text("現在の表記: " + Array(Set(draft.items.flatMap(\.wordings))).sorted().joined(separator: " / "))
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            if !patch.isEmpty { Button("投稿用項目の変更を取り消す") { patch = PostingPatch() }.font(.caption) }
            Divider()
        }
    }
}

/// 選択色だけに頼らず、チェックと背景で現在の要否を示す。
struct CreditRequirementButton: View {
    let required: Bool
    let selected: Bool
    let choose: () -> Void

    private var title: String { required ? "必要" : "不要" }

    var body: some View {
        Button(action: choose) {
            Label(title, systemImage: selected ? "checkmark.circle.fill" : "circle")
                .fontWeight(selected ? .semibold : .regular)
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(selected ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 5))
                .overlay(RoundedRectangle(cornerRadius: 5)
                    .strokeBorder(selected ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: selected ? 2 : 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("クレジット表記 " + title)
        .accessibilityValue(selected ? "選択中" : "未選択")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
