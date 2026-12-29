import SozaiCore
import SwiftUI

@main
struct SozaiChoApp: App {
    @StateObject private var keys = KeyController()
    var body: some Scene {
        Window("素材帖", id: "library") {
            LibraryView(keys: keys)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 706)
        .commands { ShortcutMenu(keys: keys) }
    }
}

extension Library {
    var title: String {
        switch self {
        case .materials: "素材"
        case .footage: "撮影映像"
        case .works: "作品"
        }
    }

    var icon: String {
        switch self {
        case .materials: "square.3.layers.3d"
        case .footage: "film"
        case .works: "play.rectangle"
        }
    }
}

@MainActor
final class LibraryModel: ObservableObject {
    let preview = PreviewPlayer()
    @Published var draft = LibraryFolders()
    @Published private(set) var folders = LibraryFolders()
    @Published private(set) var errorMessage: String?
    @Published private(set) var results: [Library: ScanResult] = [:] {
        didSet { updateList() }
    }
    private(set) var revision = 0
    @Published private(set) var busy = false
    private(set) var catalog: Catalog?
    @Published private(set) var library: Library = .materials
    @Published var query = LibraryQuery() {
        didSet { updateList() }
    }
    private(set) var visible: [Asset] = []
    @Published var scrollID: Int64?
    @Published var revealID: Int64?

    func move(_ action: KeyAction, columns: Int) {
        guard !visible.isEmpty, let delta = action.delta(columns: columns) else { return }
        let current = selected?.id
        let index = visible.firstIndex(where: { $0.id == current })
        let next = min(visible.count - 1, max(0, index.map { $0 + delta } ?? 0))
        selection.select(visible[next].id, in: visible, extend: action.extendsSelection)
        revealID = visible[next].id
    }
    @Published var selection = AssetSelection() {
        didSet { updateSelection() }
    }
    private(set) var chosen: [Asset] = []
    @Published var dragFailed = false
    @Published var enlarged: Asset?
    @Published var showsDetails = true
    @Published private(set) var setupError: String?
    @Published var setup = false {
        didSet {
            if !setup {
                setupError = nil
                draft = folders
            }
        }
    }

    var items: [Asset] { results[library]?.items ?? [] }
    private func updateList() {
        visible = query.results(in: items)
        updateSelection()
    }

    private func updateSelection() {
        chosen = selection.items(in: visible)
        dragFailed = false
    }

    func toggleFavorite() async {
        guard !busy, let catalog, let selected else { return }
        busy = true
        defer { busy = false }
        do {
            let value = try await catalog.toggleFavorite(id: selected.id)
            results[selected.library]?.setFavorite(value, id: selected.id)
            errorMessage = nil
        } catch {
            errorMessage = "お気に入りの変更を保存できませんでした"
        }
    }
    var selected: Asset? { selection.primary(in: chosen) }

    func togglePlayback() {
        guard let selected, [.audio, .video].contains(MediaType(selected.file)) else { return }
        preview.toggle(selected.file)
    }

    func enlargeSelection() {
        // ショートカットの登録時から選択が変わっている場合がある。
        guard let selected, MediaType(selected.file) == .image else { return }
        enlarged = selected
    }

    func switchTo(_ next: Library) async {
        guard !busy else { return }
        library = next
        selection = AssetSelection()
        query = LibraryQuery()
        if results[next] == nil { await reload() }
    }

    func reload() async {
        guard let catalog, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            revision += 1
            results[library] = try await catalog.scan(library)
            errorMessage = nil
        } catch {
            errorMessage = "フォルダを読み込めませんでした"
        }
    }

    func open() async {
        guard catalog == nil, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let database = try Catalog()
            folders = try await database.folders()
            draft = folders
            catalog = database
            errorMessage = nil
            results[.materials] = try await database.scan(.materials)
        } catch {
            errorMessage = "台帳またはフォルダ設定を読み込めませんでした。保存先を確認してください。"
        }
    }

    func choose(_ library: Library) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "選択"
        panel.title = library.title + "のフォルダを選択"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try draft.choose(url, for: library)
            setupError = nil
        } catch FolderError.duplicateDirectory {
            setupError = "別の種類に設定したフォルダです。種類ごとに別の場所を選んでください。"
        } catch {
            setupError = "選択したフォルダを開けませんでした。"
        }
    }

    func apply() async {
        guard let catalog, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await catalog.save(draft)
            folders = draft
            revision += 1
            results = [:]
            errorMessage = nil
            setupError = nil
            for library in Library.allCases where folders.paths[library] != nil {
                results[library] = try await catalog.scan(library)
            }
        } catch {
            setupError = "登録または読み込みに失敗しました。保存先とフォルダの状態を確認してください。"
        }
    }
}
