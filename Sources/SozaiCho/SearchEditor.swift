import SozaiCore
import SwiftUI

@MainActor
private final class SearchForm: ObservableObject {
    @Published var id: UUID?
    @Published var query = LibraryQuery()
    @Published var name = ""
    @Published var error: String?
    @Published var confirming = false
}

struct SearchEditor: View {
    @ObservedObject var settings: SidebarSettings
    @ObservedObject var model: LibraryModel
    @StateObject private var form = SearchForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text("検索条件").font(.title2.bold())
                Spacer()
                Text("\(model.library.title)  ·  \(form.query.results(in: model.items).count) 件").foregroundStyle(.secondary)
            }
            Picker("編集する検索", selection: $form.id) {
                Text("新規（現在の条件から）").tag(nil as UUID?)
                ForEach(settings.book.entries.filter { $0.library == model.library }) { search in
                    Text(search.name).tag(Optional(search.id))
                }
            }
            .onChange(of: form.id, initial: true) { _, id in
                let saved = id.flatMap { settings.book.entry($0) }
                form.query = saved?.query ?? model.query
                form.name = saved?.name ?? ""
                form.error = nil
            }
            Divider()
            TextField("検索語を空白で区切って入力", text: $form.query.text)
                .textFieldStyle(.roundedBorder).accessibilityLabel("検索語")
            if model.library == .materials {
                Picker("種類", selection: $form.query.type) {
                    Text("すべて").tag(nil as MediaType?)
                    ForEach([MediaType.image, .audio, .video, .timeline], id: \.self) { type in
                        Text(type.name).tag(Optional(type))
                    }
                }
                Toggle("配布元未登録", isOn: $form.query.missingSource)
            }
            if model.library != .works {
                Toggle("利用条件が未確認・再確認", isOn: Binding(
                    get: { form.query.needsLicense == true }, set: { form.query.needsLicense = $0 ? true : nil }
                ))
                Picker("使用履歴", selection: $form.query.usage) {
                    Text("指定なし").tag(nil as UsageFilter?)
                    ForEach(UsageFilter.allCases, id: \.self) { filter in Text(filter.rawValue).tag(Optional(filter)) }
                }
            }
            if model.library == .works {
                Picker("投稿先の要確認", selection: $form.query.uncheckedPlatform) {
                    Text("指定なし").tag(nil as Platform?)
                    ForEach(Platform.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
                }
                Picker("表示", selection: $form.query.workFilter) {
                    Text("すべての作品").tag(nil as WorkFilter?)
                    ForEach(WorkFilter.allCases, id: \.self) { choice in
                        Text(choice.rawValue).tag(Optional(choice))
                    }
                }
            }
            if model.library == .footage {
                Picker("印", selection: $form.query.takeMark) {
                    Text("すべて").tag(nil as TakeMark?)
                    ForEach(TakeMark.allCases, id: \.self) { mark in Text(mark.rawValue).tag(Optional(mark)) }
                }
                Picker("長さ", selection: $form.query.shorterThan) {
                    Text("指定なし").tag(nil as Int?)
                    ForEach([5, 10, 15, 30, 60, 120, 300], id: \.self) { limit in
                        Text("\(limit) 秒未満").tag(Optional(limit))
                    }
                }
            }
            Toggle("お気に入りのみ", isOn: $form.query.favoritesOnly)
            Divider()
            TextField("検索の名前", text: $form.name).textFieldStyle(.roundedBorder)
            if form.id != nil {
                HStack {
                    Button("削除…", role: .destructive) { form.confirming = true }
                    Spacer()
                    Button("現在の絞り込みを使う") { form.query = model.query }
                    Button("別名で保存") { save(replacing: nil) }
                }
                Text("別名で保存するときは、先に名前を変更してください。").font(.caption).foregroundStyle(.secondary)
            }
            if settings.readFailed { Text("検索を読み込めません。保存は停止しています。").foregroundStyle(.red) }
            if let error = form.error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("キャンセル") { settings.searching = false }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("適用のみ") { apply() }
                Button(form.id == nil ? "保存して適用" : "更新して適用") { save(replacing: form.id) }
                    .keyboardShortcut(.defaultAction).disabled(settings.readFailed)
            }
        }
        .padding(24).frame(width: 448).buttonStyle(.automatic)
        .alert("この検索を削除しますか？", isPresented: $form.confirming) {
            Button("削除", role: .destructive) { remove() }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("素材やメモは残ります。") }
    }

    private func apply() {
        model.query = form.query
        settings.searching = false
    }

    private func save(replacing id: UUID?) {
        var book = settings.book
        do {
            try book.save(form.query, name: form.name, in: model.library, replacing: id)
            try settings.store(book)
            apply()
        } catch SearchError.duplicate { form.error = "同じ名前の検索があります。別の名前を入力してください。" }
        catch SearchError.empty { form.error = "検索の名前を入力してください。" }
        catch { form.error = "検索を保存できませんでした。" }
    }

    private func remove() {
        guard let id = form.id else { return }
        var book = settings.book
        book.delete(id)
        do {
            try settings.store(book)
            settings.layout.hidden.remove(.saved(id))
            settings.searching = false
        } catch { form.error = "検索を削除できませんでした。" }
    }
}
