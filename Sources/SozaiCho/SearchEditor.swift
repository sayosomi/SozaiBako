import SozaiCore
import SwiftUI

@MainActor
private final class SearchForm: ObservableObject {
    @Published var id: UUID?
    @Published var name = ""
    @Published var error: String?
    @Published var confirming = false
    var beforeEditing: LibraryQuery?
    @Published var low = ""
    @Published var high = ""
    var range: LengthRange? { LengthRange(low, high) }

    func load(_ range: LengthRange) {
        low = MediaTime.input(range.lower)
        high = MediaTime.input(range.upper)
    }
}

private extension MaterialField {
    var label: String {
        switch self {
        case .source: AssetField.source.label
        case .author: AssetField.author.label
        case .tag: AssetField.tags.label
        case .date: AssetField.acquired.label
        case .memo: AssetField.note.label
        case .title: AssetField.title.label
        case .niconico: "ニコニコ作品ID"
        case .credit: "表記文"
        }
    }
}

struct SearchEditor: View {
    @ObservedObject var settings: SidebarSettings
    @ObservedObject var model: LibraryModel
    let colors: Palette
    let compact: Bool
    @StateObject private var form = SearchForm()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("検索条件").font(.headline)
                Spacer()
                Button("すべて解除") {
                    form.id = nil
                    form.name = ""
                    form.error = nil
                    setRange(LengthRange())
                    model.query = LibraryQuery()
                }.foregroundStyle(colors.blue)
                Button { settings.searching = false } label: {
                    Image(systemName: "xmark").frame(width: 22, height: 26)
                }.accessibilityLabel("検索条件を閉じる")
            }.padding(.horizontal, 16).padding(.vertical, 9)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    TextField("例 type:audio tag:雨 -雷", text: $model.query.expression)
                        .accessibilityLabel("検索条件の式")
                    if compact { SearchChips(query: $model.query, colors: colors) }
                    Text("空白・&& すべて　|| いずれか　- 除外\nタグの完全一致は tag:=雨")
                        .font(.caption).foregroundStyle(colors.secondary)
                    Divider()
                    if compact && settings.entries(in: model.library).contains(.companions) &&
                        !settings.entries(.companions, in: model.library).isEmpty {
                        companionControls.disabled(model.query.problem != nil)
                        Divider()
                    }
                    lengthControls.disabled(model.query.problem != nil || (model.library == .footage && model.query.type == .image))
                    Divider()
                    if model.library == .footage {
                        resolutionControls.disabled(model.query.problem != nil)
                        Divider()
                    }
                    sortControls
                    Divider()
                    filters.disabled(model.query.problem != nil)
                    Divider()
                    saved
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            HStack {
                Button(form.id == nil ? "保存して適用" : "更新して適用") { save(replacing: form.id) }
                    .disabled(settings.readFailed || form.range == nil || model.query.problem != nil)
                Spacer()
                Button(model.searchProgress ?? "\(model.visible.count)件を表示") {
                    settings.searching = false
                }
                .disabled(form.range == nil)
                .buttonStyle(.borderedProminent).tint(colors.blue).foregroundStyle(colors.base)
            }
            .buttonStyle(.bordered).padding(13)
        }
        .textFieldStyle(.roundedBorder)
        .toggleStyle(.checkbox)
        .onChange(of: model.query.lengthRange, initial: true) { _, range in
            if form.range != range { form.load(range) }
        }
        .alert("この検索を削除しますか？", isPresented: $form.confirming) {
            Button("削除", role: .destructive) { remove() }
            Button("キャンセル", role: .cancel) {}
        } message: { Text("素材やメモは残ります。") }
    }

    private func setRange(_ range: LengthRange) {
        form.load(range)
        model.query.lengthRange = range
    }

    private func bound(_ field: ReferenceWritableKeyPath<SearchForm, String>) -> Binding<String> {
        Binding(get: { form[keyPath: field] }, set: { value in
            form[keyPath: field] = value
            if let range = form.range { model.query.lengthRange = range }
        })
    }

    private var companionControls: some View {
        let rows = settings.entries(.companions, in: model.library)
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Label("付属ファイル", systemImage: "doc.on.doc").font(.headline)
                Spacer()
                Button("解除") { model.query.clearCompanionFilters() }
                    .disabled(model.query.companionFilters.isEmpty).foregroundStyle(colors.blue)
            }
            ForEach(rows, id: \.self) { row in
                if case .companion(let filter) = row {
                    let active = model.query.companionFilters.contains(filter)
                    let count = model.sidebarCount(row, book: settings.book)
                    Button { model.query.toggleCompanionFilter(filter) } label: {
                        HStack {
                            Image(systemName: filter.icon).frame(width: 17)
                            Text(filter.label(in: model.library)).fontWeight(active ? .semibold : .regular)
                            Spacer()
                            Text("\(count)").font(.caption).monospacedDigit()
                        }.padding(.horizontal, 9).frame(height: 31)
                            .foregroundStyle(active ? colors.accent : colors.text)
                            .background(active ? colors.accent.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }
    }

    private var lengthControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("長さ", systemImage: "clock").font(.headline)
                Spacer()
                Button("解除") { setRange(LengthRange()) }.foregroundStyle(colors.blue)
            }
            HStack(spacing: 5) {
                TextField("下限なし", text: bound(\.low)).accessibilityLabel("長さの下限")
                Text("以上 〜")
                TextField("上限なし", text: bound(\.high)).accessibilityLabel("長さの上限")
                Text("未満")
            }.monospacedDigit()
            if form.range == nil {
                Text("秒数と範囲を確認してください。上限は下限より大きい値です。")
                    .font(.caption).foregroundStyle(colors.warning)
            } else {
                Text("秒（0.5）または分:秒（1:30）で入力").font(.caption).foregroundStyle(colors.secondary)
            }
            HStack(spacing: 5) {
                if model.library == .materials {
                    preset("0.5秒未満", 0.5)
                    preset("1秒未満", 1)
                    preset("3秒未満", 3)
                    preset("1〜3分", 180, lower: 60)
                } else {
                    preset("5秒未満", 5)
                    preset("15秒未満", 15)
                    preset("30秒未満", 30)
                    preset("1分未満", 60)
                }
            }
        }
    }

    private func preset(_ title: String, _ upper: Double, lower: Double? = nil) -> some View {
        let range = LengthRange(lower: lower, upper: upper)
        let selected = form.range == range
        return Button { setRange(range) } label: {
            Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.85)
                .padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 25)
                .foregroundStyle(selected ? colors.accent : colors.text)
                .background(selected ? colors.accent.opacity(0.14) : colors.raised, in: RoundedRectangle(cornerRadius: 5))
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var resolutionControls: some View {
        let choices = model.query.sizeOptions(in: model.items)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("解像度", systemImage: "display").font(.headline)
                Spacer()
                Button("解除") { model.query.resolutions = nil }
                    .foregroundStyle(colors.blue).disabled(model.query.resolutions == nil)
                    .accessibilityLabel("解像度を解除")
            }
            if choices.isEmpty { Text("撮影映像がありません").foregroundStyle(colors.secondary) }
            ForEach(choices, id: \.size) { option in
                let size = option.size
                let checked = model.query.resolutions?.contains(size) == true
                Toggle(isOn: Binding(get: { checked }, set: { enabled in
                    if enabled != (model.query.resolutions?.contains(size) == true) { model.query.toggleSize(size) }
                })) {
                    HStack {
                        Image(systemName: size == .unknown ? "questionmark" :
                              (size.portrait ? "rectangle.portrait" : "rectangle")).frame(width: 16)
                        Text(size.label)
                        if let name = size.standardName {
                            Text(name).font(.caption).foregroundStyle(colors.secondary)
                        }
                        Spacer()
                        Text("\(option.count)本").font(.caption).foregroundStyle(colors.secondary)
                    }
                    .monospacedDigit().foregroundStyle(checked ? colors.blue : colors.text)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(size.label + "、\(option.count)本")
            }
        }
    }

    private var sortControls: some View {
        Picker("並べ替え", selection: $model.query.sort) {
            Text("標準順").tag(nil as LibrarySort?)
            ForEach(LibrarySort.options(in: model.library), id: \.self) { sort in
                Text(sort.rawValue).tag(Optional(sort))
            }
        }
        .pickerStyle(.radioGroup)
    }

    @ViewBuilder private var filters: some View {
        if model.library == .materials {
            if !model.folders.materialPaths.isEmpty || model.query.materialFolder != nil {
                Picker("場所", selection: $model.query.materialFolder) {
                    Text("すべて").tag(nil as String?)
                    if let current = model.query.materialFolder, !model.folders.materialPaths.contains(current) {
                        Text("登録解除済み").tag(Optional(current))
                    }
                    ForEach(model.folders.materialPaths, id: \.self) { path in
                        Text(model.folders.displayName(for: path)).tag(Optional(path)).help(path)
                    }
                }
            }
            Picker("種類", selection: $model.query.type) {
                Text("すべて").tag(nil as MediaType?)
                ForEach([MediaType.image, .audio, .video, .timeline, .project, .other], id: \.self) { type in
                    Text(type.name).tag(Optional(type))
                }
            }
            Toggle(InboxFilter.title, isOn: Binding(
                get: { model.query.inbox == .latest }, set: { model.query.inbox = $0 ? .latest : nil }
            )).help(InboxFilter.hint)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("未入力の項目").font(.headline)
                Text("選んだ項目がすべて空欄の素材を表示します。")
                    .font(.caption).foregroundStyle(colors.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), alignment: .leading)], spacing: 8) {
                    ForEach(MaterialField.allCases, id: \.self) { field in
                        Toggle(field.label, isOn: Binding(
                            get: { model.query.missingFields.contains(field) },
                            set: { model.query.setMissing(field, $0) }
                        ))
                    }
                }
            }
            Divider()
        }
        if model.library != .works {
            Toggle("利用条件が未確認・再確認", isOn: Binding(
                get: { model.query.needsLicense == true }, set: { model.query.needsLicense = $0 ? true : nil }
            ))
            Picker("使用履歴", selection: $model.query.usage) {
                Text("指定なし").tag(nil as UsageFilter?)
                ForEach(UsageFilter.allCases, id: \.self) { filter in Text(filter.rawValue).tag(Optional(filter)) }
            }
        }
        if model.library == .works {
            Picker("投稿先の要確認", selection: $model.query.uncheckedPlatform) {
                Text("指定なし").tag(nil as Platform?)
                ForEach(Platform.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }
            Picker("表示", selection: $model.query.workFilter) {
                Text("すべての作品").tag(nil as WorkFilter?)
                ForEach(WorkFilter.allCases, id: \.self) { choice in
                    Text(choice.rawValue).tag(Optional(choice))
                }
            }
        }
        if model.library == .footage {
            Picker("種類", selection: $model.query.type) {
                Text("すべて").tag(nil as MediaType?)
                Text("映像").tag(Optional(MediaType.video))
                Text("写真").tag(Optional(MediaType.image))
            }
            Picker("印", selection: $model.query.takeMark) {
                Text("すべて").tag(nil as TakeMark?)
                ForEach(TakeMark.allCases, id: \.self) { mark in Text(mark.rawValue).tag(Optional(mark)) }
            }.disabled(model.query.type == .image)
        }
        Toggle("お気に入りのみ", isOn: $model.query.favoritesOnly)
    }

    @ViewBuilder private var saved: some View {
        Picker("保存した検索", selection: $form.id) {
            Text("新規").tag(nil as UUID?)
            ForEach(settings.book.entries.filter { $0.library == model.library }) { search in
                Text(search.name).tag(Optional(search.id))
            }
        }
        .onChange(of: form.id) { _, id in
            let entry = id.flatMap { settings.book.entry($0) }
            if let entry {
                if form.beforeEditing == nil { form.beforeEditing = model.query }
                form.load(entry.query.lengthRange)
                model.query = entry.query
            } else { form.beforeEditing = nil }
            form.name = entry?.name ?? ""
            form.error = nil
        }
        TextField("検索の名前", text: $form.name).accessibilityLabel("検索の名前")
        if form.id != nil {
            if let before = form.beforeEditing {
                Button("編集前の絞り込みを使う") {
                    form.load(before.lengthRange)
                    model.query = before
                }.foregroundStyle(colors.blue)
            }
            HStack {
                Button("削除…", role: .destructive) { form.confirming = true }
                Spacer()
                Button("別名で保存") { save(replacing: nil) }.disabled(settings.readFailed || form.range == nil || model.query.problem != nil)
            }.buttonStyle(.bordered)
        }
        if settings.readFailed { Text("検索を読み込めません。保存は停止しています。").foregroundStyle(colors.warning) }
        if let error = form.error { Text(error).foregroundStyle(colors.warning) }
    }

    private func save(replacing id: UUID?) {
        guard form.range != nil, model.query.problem == nil else { return }
        var book = settings.book
        do {
            try book.save(model.query, name: form.name, in: model.library, replacing: id)
            try settings.store(book)
            settings.searching = false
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
