import SozaiCore
import SwiftUI

/// ボタンを表示した時の原本と所属を保持し、別の選択への適用を防ぐ。
struct QuickTagTarget: Equatable {
    let assets: [Asset]
    let claims: MaterialGroupClaims

    var common: [String] {
        guard let first = assets.first else { return [] }
        var tags = [String]()
        for tag in first.tagList where !TagText.contains(tags, equivalentTo: tag) { tags.append(tag) }
        for item in assets.dropFirst() {
            if tags.isEmpty { break }
            let current = item.tagList
            tags.removeAll { !TagText.contains(current, equivalentTo: $0) }
        }
        return tags
    }

    func suggestions(_ history: [String]) -> [String] {
        var seen = common, options = [String]()
        for tag in history where !TagText.contains(seen, equivalentTo: tag) {
            options.append(tag)
            seen.append(tag)
            if options.count == 4 { break }
        }
        return options
    }
}

@MainActor
private final class ImageHover: ObservableObject {
    @Published var active = false
}

struct GroupImageAction: ViewModifier {
    let compact: Bool
    let group: () -> Void
    @StateObject private var hover = ImageHover()

    func body(content: Content) -> some View {
        content.overlay(alignment: .bottomLeading) {
            Button(action: group) {
                HStack(spacing: 4) {
                    Image(systemName: "square.stack.3d.up.fill")
                    if hover.active {
                        Text(compact ? "代表にする" : "代表にしてまとめる")
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .font(.caption.bold())
                .padding(.horizontal, 6)
                .frame(minWidth: 28, maxWidth: hover.active ? .infinity : nil, minHeight: 28)
                .foregroundStyle(.white)
                .background(Color(red: 0.20, green: 0.18, blue: 0.29).opacity(0.94), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .accessibilityLabel("代表にしてまとめる")
            .buttonStyle(.plain).help("この画像を代表にして、選択中の画像をまとめる")
            .padding(.horizontal, 5).padding(.bottom, 25)
        }
        .onHover { hover.active = $0 }
    }
}

@MainActor
private final class QuickTagInput: ObservableObject {
    @Published var text = ""
    @Published var recent: [String] = []
}

struct QuickTags: View {
    let target: QuickTagTarget
    @ObservedObject var model: LibraryModel
    let colors: Palette
    @StateObject private var input = QuickTagInput()
    @FocusState private var editing: Bool
    private let grid = [GridItem(.adaptive(minimum: 83), spacing: 6)]

    var body: some View {
        let common = target.common
        let tags = TagText.input(input.text)
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("共通タグ").font(.headline)
                Spacer()
                Text("\(target.assets.count) 件が対象").font(.caption).foregroundStyle(colors.secondary)
            }
            if !common.isEmpty {
                LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
                    ForEach(common, id: \.self) { tag in
                        chip(tag, attached: true)
                    }
                }
            }
            HStack(spacing: 5) {
                TextField("タグを追加", text: $input.text)
                    .textFieldStyle(.plain).focused($editing)
                    .onSubmit { submit() }
                Button { submit() } label: {
                    Image(systemName: "return").foregroundStyle(colors.blue)
                        .frame(width: 22, height: 22).contentShape(Rectangle())
                }.disabled(tags?.isEmpty != false).accessibilityLabel("入力したタグを追加")
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(colors.base, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(editing ? colors.accent : colors.border))
            if tags == nil {
                Text("引用符や区切りを確認してください").font(.caption).foregroundStyle(colors.warning)
            } else if editing {
                Text("スペースで区切り、↩ で追加").font(.caption).foregroundStyle(colors.secondary)
            }
            if !input.recent.isEmpty {
                Text("最近使ったタグ").font(.caption.bold()).foregroundStyle(colors.secondary)
                LazyVGrid(columns: grid, alignment: .leading, spacing: 6) {
                    ForEach(input.recent, id: \.self) { tag in
                        Button {
                            editing = false
                            Task { _ = await model.addQuickTags([tag], to: target) }
                        } label: { chip(tag, attached: false) }
                        .buttonStyle(.plain).accessibilityLabel("「\(tag)」を追加")
                    }
                }
            }
        }
        .task(id: target) {
            let history = (try? await model.catalog?.recentTags(for: target.assets)) ?? []
            guard !Task.isCancelled else { return }
            input.recent = target.suggestions(history)
        }
        .disabled(model.busy)
    }

    private func chip(_ tag: String, attached: Bool) -> some View {
        HStack(spacing: 4) {
            if !attached { Image(systemName: "plus").font(.caption.bold()) }
            Text(tag).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, minHeight: 26).padding(.horizontal, 5)
        .foregroundStyle(attached ? colors.accent : colors.text)
        .background(attached ? colors.accent.opacity(0.12) : colors.raised, in: RoundedRectangle(cornerRadius: 7))
        .help(tag)
    }

    private func submit() {
        let text = input.text
        guard let tags = TagText.input(text), !tags.isEmpty else { return }
        editing = false
        Task {
            if await model.addQuickTags(tags, to: target), input.text == text { input.text = "" }
        }
    }
}
