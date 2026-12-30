import SozaiCore
import SwiftUI

struct RegistrationEditor: View {
    @ObservedObject var session: RegistrationSession
    @ObservedObject var model: LibraryModel
    @ObservedObject var keys: KeyController
    let compact: Bool
    @Environment(\.colorScheme) private var scheme
    private var colors: Palette { Palette(scheme: scheme) }
    private enum Target { case grid, tag }
    @FocusState private var focus: Target?
    @FocusState private var fieldFocus: AssetField?
    @FocusState private var postingFocus: Bool
    private var count: Int { session.selection.selected.count }
    private var columns: Int { compact ? 3 : 4 }
    private var picking: Bool { !compact || !session.editing }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("まとめて入力", systemImage: "tray.and.arrow.down").font(.title2.bold())
                Spacer()
                Text("\(count) / \(session.assets.count) 件を選択").bold().monospacedDigit().foregroundStyle(colors.purple)
            }
            Divider()
            HStack(spacing: 14) {
                if picking { grid }
                if !compact { Divider() }
                if !compact || session.editing { form }
            }.frame(height: compact ? 398 : 455)
            if let error = session.error { Text(error).foregroundStyle(colors.warning).fixedSize(horizontal: false, vertical: true) }
            footer
        }
        .padding(18).frame(width: compact ? 414 : 900)
        .background(colors.surface).foregroundStyle(colors.text).buttonStyle(.automatic)
        .disabled(session.saving).interactiveDismissDisabled(session.saving || (compact && session.editing))
        .onExitCommand {
            if compact && session.editing { session.editing = false; focus = .grid }
            else { model.postponeRegistration() }
        }
        .onAppear { if picking { focus = .grid } }
        .task {
            session.recent = (try? await model.catalog?.recentSources(in: model.items)) ?? []
            session.recentTags = (try? await model.catalog?.recentTags(for: session.assets)) ?? []
        }
    }

    private var footer: some View {
        HStack {
            let left = session.assets.count - count
            Text(left == 0 ? "選択した素材に保存" : "\(left) 件は変更しません")
                .foregroundStyle(.secondary).font(.callout).lineLimit(2)
            Spacer(minLength: 2)
            if compact && session.editing {
                Button("対象に戻る") { session.editing = false; focus = .grid }.keyboardShortcut(.cancelAction)
            } else {
                Button("あとで") { model.postponeRegistration() }.keyboardShortcut(.cancelAction)
            }
            if compact && picking {
                Button("情報を入力") { session.editing = true }.disabled(count == 0)
            } else {
                Button("\(count) 件に保存") { Task { await model.saveRegistration(session) } }
                    .keyboardShortcut(.return, modifiers: .command).disabled(count == 0 || model.busy || session.formForSave == nil)
                    .buttonStyle(.borderedProminent).tint(colors.purple)
            }
        }
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button("全選択") { session.selection.selectAll(true); focus = .grid }
                Button("全解除") { session.selection.selectAll(false); focus = .grid }
                Button("反転") { session.selection.invert(); focus = .grid }
            }
            ScrollViewReader { reader in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: columns), spacing: 10) {
                        ForEach(session.assets.indices, id: \.self) { index in
                            tile(index).id(index)
                        }
                    }.padding(3)
                }
                .onChange(of: session.cursor) { _, index in reader.scrollTo(index) }
                .focusable().focusEffectDisabled().focused($focus, equals: .grid)
                .onKeyPress(phases: [.down, .repeat]) { handle($0) }
            }
            Text(keys.help("選択・解除", .preview) + "　⇧クリックで範囲選択").font(.callout).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
    }

    private func tile(_ index: Int) -> some View {
        let item = session.assets[index]
        let type = MediaType(item.file)
        let selected = session.selection.selected.contains(item.id)
        return Button {
            session.cursor = index
            session.selection.toggle(index, range: NSEvent.modifierFlags.contains(.shift))
            focus = .grid
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .topTrailing) {
                    RoundedRectangle(cornerRadius: 6).fill(colors.raised)
                    if type == .image { Picture(file: item.file, colors: colors).opacity(selected ? 1 : 0.4) }
                    else {
                        Image(systemName: type.icon).font(.title).foregroundStyle(type.tint(colors))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3).foregroundStyle(selected ? colors.purple : colors.secondary)
                        .background(colors.base, in: Circle()).padding(4)
                }.frame(height: 72).clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(selected ? colors.purple : colors.border))
                Text(item.rowTitle).font(.caption).lineLimit(1).truncationMode(.middle)
            }.padding(3).contentShape(Rectangle())
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(session.cursor == index && focus == .grid ? colors.blue : .clear, lineWidth: 2))
        }.buttonStyle(.plain).accessibilityLabel(item.rowTitle)
            .accessibilityAddTraits(selected ? .isSelected : []).help(item.file.lastPathComponent)
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard focus == .grid else { return .ignored }
        if press.key == "a", press.modifiers == .command {
            session.selection.selectAll(true)
            return .handled
        }
        guard let event = NSApp.currentEvent, let action = keys.listAction(event) else { return .ignored }
        if let delta = action.delta(columns: columns) {
            session.cursor = min(session.assets.count - 1, max(0, session.cursor + delta))
            if action.extendsSelection { session.selection.toggle(session.cursor, range: true) }
            return .handled
        }
        if event.isARepeat { return .handled }
        switch action {
        case .preview: session.selection.toggle(session.cursor)
        case .openWork: if count > 0 { session.editing = true }
        case .materialInfo, .materialSource: session.editing = true; session.jump = .source
        case .materialTags: session.editing = true; session.jump = .tags
        case .materialLicense: session.editing = true; session.jump = .note
        default: return .ignored
        }
        return .handled
    }

    private var form: some View {
        ScrollViewReader { reader in
            fields
                .onChange(of: session.jump, initial: true) { _, target in
                    guard let target else { return }
                    reader.scrollTo(target)
                    switch target {
                    case .source: fieldFocus = .source
                    case .tags: focus = .tag
                    case .note: postingFocus = true
                    default: break
                    }
                    session.jump = nil
                }
        }
    }

    private var fields: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(keys.help("共通の素材情報", .materialSource)).font(.headline).foregroundStyle(colors.blue)
                InfoFields(values: $session.form.fields, posting: $session.form.posting, postingFocus: $postingFocus, recent: session.recent, assets: session.selected,
                           filling: true, focused: $fieldFocus).id(AssetField.source)
                Divider()
                tags.id(AssetField.tags)

            }.textFieldStyle(.roundedBorder).padding(5)
        }.frame(width: compact ? 378 : 380)
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(keys.help("共通タグ", .materialTags)).font(.headline).foregroundStyle(colors.blue)
            HStack {
                TextField("BGM 静か 春", text: $session.newTag)
                    .accessibilityLabel("タグを検索・追加（スペース区切り）")
                    .focused($focus, equals: .tag)
                    .onSubmit { session.addInput() }
                Button("追加") { session.addInput() }.disabled(TagText.input(session.newTag)?.isEmpty != false)
            }
            if TagText.input(session.newTag) == nil {
                Text("タグの引用符と区切り文字を確認してください。").font(.caption).foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 106))]) {
                ForEach(session.form.tags + session.suggestions, id: \.self) { tag in
                    let selected = session.form.tags.contains(tag)
                    Button {
                        if selected { session.form.tags.removeAll { $0 == tag } }
                        else { session.choose(tag) }
                    } label: {
                        Label(tag, systemImage: selected ? "checkmark.circle.fill" : "plus")
                            .foregroundStyle(selected ? colors.purple : colors.text)
                            .frame(maxWidth: .infinity).padding(5)
                            .background(selected ? colors.purple.opacity(0.16) : colors.raised, in: Capsule())
                    }.buttonStyle(.plain).help(selected ? "外す · " + tag : tag)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.lineLimit(1).controlSize(.small)
        }
    }
}

struct RegistrationNotice: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var keys: KeyController
    let colors: Palette

    var body: some View {
        if let paused = model.paused {
            HStack {
                Text("下書き · \(paused.selection.selected.count) 件選択").lineLimit(1)
                Spacer()
                Button("下書きを破棄") { model.paused = nil }.help("保存済みの素材情報は変わりません")
                Button("再開") { model.beginRegistration(resume: true) }.foregroundStyle(colors.purple)
            }.font(.callout).disabled(model.busy)
        } else if !model.batchItems.isEmpty {
            let count = model.batchItems.count
            HStack(spacing: 8) {
                Text("新着 · \(count) 件")
                    .lineLimit(1).foregroundStyle(colors.blue).help(InboxFilter.hint)
                Spacer(minLength: 0)
                if !model.query.filtersInbox { Button("閉じる") { Task { await model.deferIntake() } } }
                Button("まとめて入力") { model.beginRegistration() }
                    .help(keys.help("まとめて入力", .openWork)).fontWeight(.semibold).foregroundStyle(colors.base)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(colors.purple, in: RoundedRectangle(cornerRadius: 6))
            }.font(.callout).disabled(model.busy)
        }
    }
}
