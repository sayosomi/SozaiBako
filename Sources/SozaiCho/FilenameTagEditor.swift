import SozaiCore
import SwiftUI

/// 設定の保存と既存ファイルへの適用は独立。プレビューは保存した版のみ。
@MainActor
final class FilenameTagSession: ObservableObject {
    @Published private(set) var saved: FilenameTagRules?
    @Published var drafts: [Draft] = [] {
        didSet { if oldValue != drafts { plan = nil; sampleResult = nil } }
    }
    @Published var selectedID: UUID? { didSet { if oldValue != selectedID { sampleResult = nil } } }
    @Published var plan: FilenameTagPreview?
    @Published private(set) var working = false
    @Published private(set) var error: String?
    @Published private(set) var invalid = [UUID: String]()
    @Published var sample = "BGM_01.wav" { didSet { sampleResult = nil } }
    @Published private(set) var sampleResult: String?
    @Published var showsHelp = false
    @Published var importing = false
    enum InputField: Hashable { case pattern, tags }
    @Published private(set) var focusRequest = UUID()
    private(set) var invalidField: InputField = .pattern

    struct Draft: Identifiable, Equatable {
        var rule: FilenameTagRule
        var text: String
        var id: UUID { rule.id }
        init(_ rule: FilenameTagRule) { self.rule = rule; text = TagText.display(rule.tags) }
        func value() throws -> FilenameTagRule {
            guard text.utf8.count <= 1024 else { throw FilenameTagError.complex }
            guard let tags = TagText.input(text), !tags.isEmpty else { throw FilenameTagError.invalidTags }
            var result = rule; result.tags = tags; return result
        }
    }
    struct ValidationInput: Equatable {
        let drafts: [Draft]
        let selected: UUID?
        let sample: String
        let working: Bool
    }

    var changed: Bool { saved.map { drafts != $0.rules.map(Draft.init) } ?? false }
    var selectedIndex: Int? { drafts.firstIndex { $0.id == selectedID } }
    var validationInput: ValidationInput { .init(drafts: drafts, selected: selectedID, sample: sample, working: working) }

    func add() {
        guard saved != nil, drafts.count < 32 else { return }
        let draft = Draft(FilenameTagRule())
        drafts.append(draft); selectedID = draft.id
    }
    func importRules(_ text: String) throws {
        guard saved != nil, !working else { throw FilenameTagError.stale }
        // 初回に自動生成した空欄だけを置き換え、編集中の下書きは維持する。
        let placeholder = drafts.count == 1 && drafts[0] == Draft(FilenameTagRule(id: drafts[0].id))
        let existing = placeholder ? [] : drafts
        let imported = try FilenameTagImport.parse(text, existingCount: existing.count).map(Draft.init)
        if placeholder { invalid.removeValue(forKey: drafts[0].id) }
        drafts = existing + imported
        selectedID = imported.first?.id
        error = nil
    }

    func removeSelected() {
        guard let index = selectedIndex else { return }
        let removed = drafts.remove(at:index)
        invalid.removeValue(forKey: removed.id)
        selectedID = drafts.isEmpty ? nil : drafts[min(index, drafts.count - 1)].id
    }

    func load(_ model: LibraryModel) async {
        guard saved == nil else { return }
        await run {
            guard let catalog = model.catalog else { throw FilenameTagError.unavailable }
            let value = try await catalog.filenameTagRules()
            saved = value; drafts = value.rules.map(Draft.init)
            selectedID = drafts.first?.id
            if drafts.isEmpty { add() }
        }
    }

    private func run(_ operation: @MainActor () async throws -> Void) async {
        guard !working else { return }
        working = true; error = nil
        defer { working = false }
        do { try await operation() } catch { self.error = error.localizedDescription }
    }

    /// 入力の度に古いタスクを打ち切る。コンパイル・評価は Catalog actor に渡す。
    func validate(_ input: ValidationInput, model: LibraryModel) async {
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
        guard let catalog = model.catalog, !working, input == validationInput else { return }
        var errors = [UUID: String]()
        for draft in input.drafts {
            guard !Task.isCancelled else { return }
            do { try await catalog.validateFilenameTagRule(draft.value()) }
            catch { errors[draft.id] = error.localizedDescription }
        }
        var result: String?
        if let selected = input.drafts.first(where: { $0.id == input.selected }), errors[selected.id] == nil, !input.sample.isEmpty {
            do {
                let sample = try await catalog.filenameTagSample(selected.value(), filename: input.sample)
                if !sample.matched { result = "一致しません" }
                else if sample.additions.isEmpty { result = "条件に一致しましたが、追加できるタグがありません。" }
                else { result = "一致: " + TagText.display(sample.additions) }
                if !selected.rule.enabled { result = (result ?? "") + "（無効なルール）" }
            } catch { result = error.localizedDescription }
        }
        guard !Task.isCancelled, input == validationInput, !working else { return }
        invalid = errors; sampleResult = result
    }

    func save(_ model: LibraryModel) async {
        await run {
            guard let catalog = model.catalog, let saved else { throw FilenameTagError.stale }
            var rules = [FilenameTagRule]()
            for draft in drafts {
                do {
                    let rule = try draft.value()
                    try await catalog.validateFilenameTagRule(rule)
                    rules.append(rule)
                } catch {
                    invalid[draft.id] = error.localizedDescription; selectedID = draft.id
                    switch error as? FilenameTagError {
                    case .invalidTags, .invalidCapture: invalidField = .tags
                    default: invalidField = .pattern
                    }
                    focusRequest = UUID()
                    throw error
                }
            }
            let next = try await catalog.saveFilenameTagRules(rules, replacing: saved)
            self.saved = next; drafts = next.rules.map(Draft.init); invalid = [:]; plan = nil
        }
    }

    func makePreview(_ model: LibraryModel) async {
        plan = nil
        await run {
            guard !changed, let catalog = model.catalog, let saved,
                  try await catalog.filenameTagRules() == saved else { throw FilenameTagError.stale }
            let next = try await catalog.previewFilenameTags()
            guard next.settingsMatch(saved) else { throw FilenameTagError.stale }
            plan = next
        }
    }

    func cancelPreview() { plan = nil; error = nil }

    func apply(_ preview: FilenameTagPreview, model: LibraryModel) async {
        await run {
            guard !changed, plan == preview else { throw FilenameTagError.stale }
            plan = nil
            try await model.applyFilenameTags(preview)
            model.autoTagsOpen = false
        }
    }
}

struct FilenameTagEditor: View {
    @ObservedObject var model: LibraryModel
    @StateObject private var session = FilenameTagSession()
    @FocusState private var focused: FilenameTagSession.InputField?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(session.plan == nil ? "自動タグ付け" : "既存素材に適用").font(.title2.bold())
            if let plan = session.plan { preview(plan) }
            else { rules }
            if let error = session.error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if session.working || model.busy { ProgressView().controlSize(.small) }
        }
        .padding(22).frame(width: 730, height: 470)
        .disabled(session.working || model.busy)
        .interactiveDismissDisabled(session.working || model.busy || session.changed || session.plan != nil)
        .task { await session.load(model) }
        .task(id: session.validationInput) { await session.validate(session.validationInput, model:model) }
        .sheet(isPresented: $session.importing) { FilenameTagImportSheet(session: session) }
        .onChange(of:session.focusRequest) { _,_ in focused = session.invalidField }
    }

    private var rules: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("新しい素材・撮影写真・映像にファイル名からタグを追加します。素材にはフォルダ設定のタグも適用します。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    List(selection: $session.selectedID) {
                        ForEach($session.drafts) { $draft in
                            HStack(spacing: 8) {
                                Toggle("有効", isOn: $draft.rule.enabled).labelsHidden()
                                    .accessibilityLabel("ルールを有効にする")
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 4) {
                                        if draft.rule.regex { Text(".*").font(.caption.monospaced()) }
                                        Text(draft.rule.pattern.isEmpty ? "新しいルール" : draft.rule.pattern)
                                            .font(.callout.weight(.medium)).lineLimit(1)
                                        if session.invalid[draft.id] != nil {
                                            Image(systemName:"exclamationmark.circle.fill").foregroundStyle(.orange)
                                                .accessibilityLabel("入力エラー")
                                        }
                                    }
                                    Text(draft.text.isEmpty ? "タグ未入力" : "→ " + draft.text)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }.tag(draft.id)
                        }
                    }
                    .listStyle(.inset).frame(maxHeight: .infinity)
                    HStack(spacing: 2) {
                        Button { session.add() } label: { Image(systemName:"plus") }
                            .disabled(session.drafts.count >= 32 || session.saved == nil)
                            .accessibilityLabel("ルールを追加")
                        Button { session.removeSelected() } label: { Image(systemName:"minus") }
                            .disabled(session.selectedIndex == nil).accessibilityLabel("選択ルールを削除")
                        Button("インポート…") { session.importing = true }
                            .disabled(session.saved == nil || session.drafts.count >= 32)
                        Spacer()
                        Text("\(session.drafts.count) / 32").font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(width: 250)
                Divider()
                if let index = session.selectedIndex {
                    ruleDetails($session.drafts[index])
                } else {
                    VStack { Text("＋ でルールを追加").foregroundStyle(.secondary); Spacer() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(maxHeight: .infinity)
            HStack {
                VStack(alignment:.leading, spacing: 3) {
                    Button("既存素材に適用…") { Task { await session.makePreview(model) } }
                        .disabled(session.changed || session.saved == nil ||
                                  (!model.folders.hasFolderTags && session.saved?.rules.contains(where: \.enabled) != true))
                    if session.changed { Text("先にルールを保存してください").font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Button("キャンセル") { model.autoTagsOpen = false }.keyboardShortcut(.cancelAction)
                Button("保存") { Task { await session.save(model) } }.keyboardShortcut("s", modifiers: .command)
                    .disabled(!session.changed)
            }
        }
    }

    private func ruleDetails(_ draft: Binding<FilenameTagSession.Draft>) -> some View {
        let value = draft.wrappedValue
        return ScrollView {
            VStack(alignment:.leading, spacing:10) {
                HStack {
                    Picker("一致方法", selection:draft.rule.regex) {
                        Text("部分一致").tag(false)
                        Text("正規表現").tag(true)
                    }.pickerStyle(.segmented).labelsHidden()
                    Button { session.showsHelp.toggle() } label: { Image(systemName:"info.circle") }
                        .buttonStyle(.borderless).help("対応する正規表現の構文")
                        .accessibilityLabel("正規表現の使い方")
                }
                TextField("ファイル名の条件",text:draft.rule.pattern).focused($focused,equals:.pattern)
                Text("拡張子を含むファイル名だけを照合します（親フォルダ名は対象外）。")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("付与するタグ（スペース区切り）",text:draft.text).focused($focused,equals:.tags)
                Text("空白を含むタグは「\"タグ名\"」のように入力できます。")
                    .font(.caption).foregroundStyle(.secondary)
                if value.rule.regex {
                    Toggle("括弧で取り出した文字をタグに使う（$1、$2 …）", isOn: draft.rule.expandCaptures)
                    if value.rule.expandCaptures {
                        Text("例：条件が 音声_(Sweet|Neutral) で、タグが 音声 $1 なら、音声_Sweet.wav に「音声」「Sweet」が付きます。")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("大文字・小文字を区別しない",isOn:Binding(
                    get:{ !draft.wrappedValue.rule.caseSensitive },
                    set:{ draft.wrappedValue.rule.caseSensitive = !$0 }
                ))
                if let invalid = session.invalid[value.id] {
                    Text(invalid).font(.callout).foregroundStyle(.red)
                }
                Divider()
                Text("例を試す").font(.headline)
                TextField("試すファイル名",text:$session.sample)
                if let result = session.sampleResult { Text(result).font(.callout) }
                if session.showsHelp {
                    Text("正規表現: ^ $ . [a-z] (a|b) * + ? {1,3} \\d \\w \\s。先読み・後方参照などは非対応。条件256バイト、各16タグ、繰り返し32回まで。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
        }
    }

    private func preview(_ plan: FilenameTagPreview) -> some View {
        VStack(alignment:.leading, spacing:12) {
            Text("登録済みの個別素材・撮影写真・映像に追加するタグです。既存タグは保持します。")
                .foregroundStyle(.secondary)
            Text("追加予定: \(plan.entries.count) 件").font(.headline)
            Table(plan.entries) {
                TableColumn("ファイル名") { entry in Text(entry.file.lastPathComponent) }
                TableColumn("場所") { entry in Text(entry.library.title + " · " + entry.file.deletingLastPathComponent().path).lineLimit(1).truncationMode(.middle) }
                TableColumn("追加するタグ") { entry in Text("+ " + TagText.display(entry.additions)) }
            }.frame(maxHeight:.infinity)
            HStack {
                Button("戻る") { session.cancelPreview() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("\(plan.entries.count) 件にタグを追加") { Task { await session.apply(plan, model:model) } }
                    .disabled(plan.entries.isEmpty)
            }
        }
    }
}

private struct FilenameTagImportSheet: View {
    @ObservedObject var session: FilenameTagSession
    @Environment(\.dismiss) private var dismiss
    @MainActor private final class Form: ObservableObject {
        @Published var text = "" { didSet { error = nil } }
        @Published var error: String?
        @Published var copied = false
    }
    @StateObject private var form = Form()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("ルールをインポート").font(.title2.bold())
                Spacer()
                Button(form.copied ? "依頼文をコピーしました" : "AIへの依頼文をコピー") {
                    NSPasteboard.general.clearContents()
                    form.copied = NSPasteboard.general.setString(FilenameTagImport.prompt, forType: .string)
                }
            }
            Text("依頼文にファイル名の例と付けたいタグを添えてAIに渡し、返ってきたJSONを貼り付けます。複数のルールは配列で追加できます。")
                .fixedSize(horizontal: false, vertical: true)
            Text(FilenameTagImport.example).font(.callout.monospaced()).textSelection(.enabled)
                .foregroundStyle(.secondary)
            TextEditor(text: $form.text).font(.body.monospaced()).accessibilityLabel("ルールのJSON")
                .border(.separator)
            if let error = form.error { Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            Text("保存するまで台帳は変わりません。追加後は「例を試す」で確認できます。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                PasteButton(payloadType: String.self) { values in form.text = values.joined(separator: "\n") }
                Spacer()
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("下書きに追加") {
                    do {
                        try session.importRules(form.text)
                        dismiss()
                    } catch { form.error = error.localizedDescription }
                }.disabled(form.text.isEmpty)
            }
        }
        .padding(22).frame(width: 600, height: 410)
    }
}
