import SozaiCore
import SwiftUI

struct TagPicker: View {
    @ObservedObject var session: TagSession
    @Environment(\.colorScheme) private var scheme
    private var colors: Palette { Palette(scheme: scheme) }
    private let grid = [GridItem(.adaptive(minimum: 108), spacing: 8)]

    var body: some View {
        let options = session.options
        let order = options.recent + options.more
        let active = order.indices.contains(session.cursor) ? order[session.cursor] : nil
        VStack(alignment: .leading, spacing: 10) {
            TagSearch(session: session).frame(height: 26)
            if !options.recent.isEmpty { group("最近使ったタグ", options.recent, active) }
            if !options.more.isEmpty {
                group(session.query.isEmpty ? "同じ種類でよく使うタグ" : "検索・追加", options.more, active)
            } else if order.isEmpty {
                Text(session.query.isEmpty ? "新しいタグは上の欄に入力して ↩ で追加" :
                     TagText.input(session.query) == nil ? "引用符を閉じるか、区切り文字を確認してください" : "↩ で入力したタグをまとめて追加")
                    .foregroundStyle(.secondary)
            }
            let added = session.edit.adding.filter { session.choices.counts[$0] == nil }
            if !added.isEmpty { group("追加するタグ", added, nil) }
        }
    }

    private func group(_ title: String, _ tags: [String], _ active: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.callout.bold()).foregroundStyle(colors.blue)
            LazyVGrid(columns: grid) {
                ForEach(tags, id: \.self) { tag in
                    let selected = session.edit.adding.contains(tag)
                    Button { session.choose(tag) } label: {
                        HStack(spacing: 5) {
                            Image(systemName: selected ? "checkmark" : "plus").font(.caption)
                            Text(tag).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity).padding(6)
                        .background(selected ? colors.purple.opacity(0.25) : colors.raised, in: Capsule())
                        .overlay(Capsule().stroke(active == tag ? colors.purple : colors.border))
                    }.buttonStyle(.plain).help(tag)
                }
            }
        }
    }
}

struct TagEditor: View {
    @ObservedObject var session: TagSession
    @ObservedObject var model: LibraryModel
    @Environment(\.colorScheme) private var scheme
    private var colors: Palette { Palette(scheme: scheme) }

    var body: some View {
        let changes = session.edit.changes(session.assets)
        VStack(alignment: .leading, spacing: 12) {
            Label("タグを編集  ·  \(session.assets.count) 件", systemImage: "tag").font(.title2.bold())
            Text("スペース区切り・↑ ↓ で候補を移動　↩ で追加　⌘↩ で保存").foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    TagPicker(session: session)
                    existing(common: true)
                    existing(common: false)
                    if !changes.isEmpty {
                        Divider()
                        Text("保存後のタグ").bold()
                        LazyVStack(alignment: .leading, spacing: 6) {
                            ForEach(changes, id: \.asset.id) { change in
                                let tags = change.fields[.tags] ?? ""
                                HStack {
                                    Text(change.asset.rowTitle).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(tags.isEmpty ? "なし" : TagText.display(TagText.stored(tags))).foregroundStyle(colors.blue)
                                }
                            }
                        }
                    }
                }.padding(3)
            }.frame(height: 335)
            if let error = session.error { Text(error).foregroundStyle(colors.warning) }
            HStack {
                Spacer()
                Button("キャンセル") { model.tags = nil }.keyboardShortcut(.cancelAction)
                Button("\(changes.count) 件に保存") { Task { await model.saveTags(session) } }
                    .keyboardShortcut(.return, modifiers: .command).disabled(changes.isEmpty)
            }
        }
        .padding(20).frame(width: 468).background(colors.surface).buttonStyle(.automatic)
        .disabled(model.busy).interactiveDismissDisabled(model.busy)
        .task { session.recent = (try? await model.catalog?.recentTags(for: session.assets)) ?? [] }
    }

    @ViewBuilder private func existing(common: Bool) -> some View {
        let counts = session.choices.counts
        let n = session.assets.count
        let tags = counts.keys.filter { (counts[$0] == n) == common }.sorted()
        if !tags.isEmpty {
            Text(common ? (n == 1 ? "現在のタグ" : "全件に付いているタグ") : "一部に付いているタグ").bold()
            ForEach(tags, id: \.self) { tag in
                let adding = session.edit.adding.contains(tag)
                let removing = session.edit.removing.contains(tag)
                HStack {
                    Text(tag).strikethrough(removing)
                    Text("\(counts[tag] ?? 0)/\(n)").foregroundStyle(.secondary)
                    Spacer()
                    if !common {
                        Button(adding ? "追加を取消" : "全件に追加") { session.edit.toggle(tag) }
                    }
                    Button(removing ? "削除を取消" : (common ? "外す" : "全件から外す")) {
                        session.edit.toggle(tag, remove: true)
                    }.foregroundStyle(colors.warning)
                }
            }
        }
    }
}
