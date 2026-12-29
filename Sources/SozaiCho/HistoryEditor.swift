import SozaiCore
import SwiftUI

struct WorkLink: View {
    let link: AppearanceInWork
    let colors: Palette
    @StateObject private var poster = PosterState()
    var highlighted = false

    var body: some View {
        HStack {
            Group {
                if let cover = link.cover { Picture(file: cover, colors: colors) }
                else if let image = poster.poster?.image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                } else { Image(systemName: "film") }
            }.frame(width: 68, height: 40).background(colors.base, in: RoundedRectangle(cornerRadius: 5))
            VStack(alignment: .leading) {
                let highlight = Color(nsColor: .alternateSelectedControlTextColor)
                Text(link.title).foregroundStyle(highlighted ? highlight : colors.blue)
                Text(link.version).font(.caption).foregroundStyle(highlighted ? highlight : colors.secondary)
            }.lineLimit(2)
        }.task(id: link.video) { if link.cover == nil { await poster.load(link.video) } }
    }
}

@MainActor
private final class HistoryForm: ObservableObject {
    @Published var choosing = false
    @Published var replacing: String?
    @Published var query = ""
    @Published var choices = [Asset]()
    @Published var error: String?
    @Published var saving = false

    func pick(_ key: String? = nil) {
        error = nil
        query = ""
        replacing = key
        choosing = true
    }

    var matches: [Asset] {
        var filter = LibraryQuery()
        filter.text = query
        return filter.results(in: choices)
    }
}

struct HistoryEditor: View {
    @ObservedObject var model: LibraryModel
    let colors: Palette
    @StateObject private var form = HistoryForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let item = model.items.first(where: { $0.id == model.historyWork }), let version = model.version(for: item) {
                HStack {
                    Text(item.rowTitle).font(.title2.bold()).lineLimit(1)
                    Spacer()
                    Picker("版", selection: Binding(get: { version.id }, set: {
                        model.activeVersions[item.id] = $0
                        form.error = nil
                    })) {
                        ForEach(item.versions) { Text($0.name).tag($0.id) }
                    }.frame(maxWidth: 210).disabled(form.choosing)
                }
                if form.choosing { chooser(version) }
                else {
                    Picker("表示", selection: $model.reviewing) {
                        Text("使用素材").tag(false)
                        Text("公開前チェック").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    if model.reviewing {
                        PublicationEditor(model: model, version: version, colors: colors)
                    } else { history(version) }
                }
            } else { Text("作品情報を読み込めませんでした") }
            if let error = form.error { Text(error).foregroundStyle(colors.warning) }
            HStack {
                Spacer()
                Button(form.choosing ? "キャンセル" : "一覧に戻る") {
                    if form.choosing { form.choosing = false; form.error = nil }
                    else { model.historyWork = nil }
                }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 670, height: 540)
            .background(colors.base).foregroundStyle(colors.text).buttonStyle(.automatic)
            .disabled(form.saving).interactiveDismissDisabled(form.saving)
            .task {
                guard let catalog = model.catalog else { return }
                do {
                    form.choices = try await catalog.scan(.materials).items
                        + catalog.scan(.footage, analyzeFootage: false).items
                } catch { form.error = "追加できる素材を取得できません" }
            }
    }

    @ViewBuilder
    private func history(_ version: WorkVersion) -> some View {
        let history = version.history
        HStack {
            Text(history.summary).font(.headline)
            Spacer()
            Button("＋ 手動で追加") { form.pick() }
        }
        if let message = history.warning { Text(message).foregroundStyle(colors.warning) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if !history.pending.isEmpty {
                    Text("要確認").foregroundStyle(colors.warning).bold()
                    ForEach(history.pending) { item in row(item, version: version) }
                    Divider()
                }
                Text("使用素材").bold()
                if history.used.isEmpty { Text("過去作品や合成済みのモデル・背景も追加できます。").foregroundStyle(colors.secondary) }
                ForEach(history.used) { item in row(item, version: version) }
                if let changes = history.edits, !changes.isEmpty {
                    Divider()
                    Text("手動の変更").bold()
                    ForEach(changes.values.sorted { $0.changed > $1.changed }) { edit in
                        HStack {
                            Text((edit.original.map { $0 + " → " } ?? "") + (edit.replacement?.name ?? "除外"))
                                .lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button("取り消す") { apply(.reset, version: version, key: edit.id) }
                        }.font(.callout)
                    }
                }
            }.padding(.trailing, 6)
        }
    }

    private func row(_ entry: SourceUse, version: WorkVersion) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                let title = entry.name + (entry.count > 1 ? "  × \(entry.count)" : "")
                if let area = entry.library, let id = entry.asset {
                    Button(title) { Task { await model.follow(area, id: id) } }
                        .buttonStyle(.plain).foregroundStyle(colors.blue).disabled(model.busy)
                } else { Text(title) }
                if let path = entry.path { Text(path).font(.caption).foregroundStyle(colors.secondary).help(path) }
                if let reason = entry.reason { Text(reason).font(.caption).foregroundStyle(colors.warning) }
            }.lineLimit(1).truncationMode(.middle)
            Spacer()
            if entry.reason != nil, let id = entry.asset {
                Button("確定") { apply(.use(id), version: version, key: entry.id) }
            }
            Button(entry.reason == nil ? "訂正" : "指定して確定") { form.pick(entry.id) }
            if version.history.edits?[entry.id] == nil {
                Button("除外") { apply(.exclude, version: version, key: entry.id) }
            }
        }.padding(10).background(colors.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func chooser(_ version: WorkVersion) -> some View {
        Text(form.replacing == nil ? "使用素材を追加" : "この素材に訂正").font(.headline)
        TextField("名前・タグ・メモで検索、またはモデルや背景の名前を入力", text: $form.query)
            .textFieldStyle(.roundedBorder).accessibilityLabel("追加する素材を検索")
        let matches = form.matches
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 5) {
                ForEach(matches) { file in
                    Button {
                        apply(.use(file.id), version: version, key: form.replacing)
                    } label: {
                        HStack {
                            Image(systemName: MediaType(file.file).icon)
                            VStack(alignment: .leading) {
                                Text(file.rowTitle)
                                Text(file.library.title + " · " + file.file.path).font(.caption)
                                    .foregroundStyle(colors.secondary)
                            }.lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Image(systemName: "plus.circle").foregroundStyle(colors.accent)
                        }.padding(8).background(colors.surface, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
            }
        }
        Button("名前だけで記録") { apply(.named(form.query), version: version, key: form.replacing) }
            .disabled(form.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    private func apply(_ action: UsageAction, version: WorkVersion, key: String?) {
        guard !form.saving else { return }
        form.saving = true
        Task {
            defer { form.saving = false }
            do {
                try await model.updateUsage(version.id, key: key, action: action)
                form.choosing = false
                form.error = nil
            } catch WorkError.duplicate { form.error = "この版にはすでに登録されています。" }
            catch { form.error = "更新できませんでした。版と保存先を確認してください。" }
        }
    }
}
