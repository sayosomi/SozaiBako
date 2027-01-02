import SozaiCore
import SwiftUI

extension Library {
    var title: String {
        switch self {
        case .materials: "素材"
        case .footage: "撮影"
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

extension FolderRoot {
    var title: String {
        switch self {
        case .materials: "素材"
        case .footage: "撮影映像"
        case .photos: "撮影写真"
        case .works: "作品"
        }
    }

    var icon: String { self == .photos ? "photo" : library.icon }
}

@MainActor
final class LibraryModel: ObservableObject {
    private let locations: StorageLocations

    init(locations: StorageLocations = .standard) { self.locations = locations }

    let preview = PreviewPlayer()
    private let watch = FolderWatch()
    private let workWatch = FolderWatch()
    private let footageWatch = FolderWatch()
    private let photoWatch = FolderWatch()
    private var detection: Task<Void, Never>?
    @Published private(set) var exportReport = ExportReport()
    @Published private(set) var exportError = false
    @Published private(set) var workWatchUnavailable = false
    private var rescan: Task<Void, Never>?
    @Published private(set) var watchUnavailable = false
    @Published private(set) var footageWatchUnavailable = false
    @Published private(set) var photoWatchUnavailable = false
    @Published private(set) var intakeNotice: String?
    @Published var draft = LibraryFolders()
    @Published private(set) var folders = LibraryFolders()
    @Published private(set) var errorMessage: String?
    @Published private(set) var results: [Library: ScanResult] = [:] {
        didSet {
            if let groups = results[.materials]?.materialGroups, undoStack.contains(where: { $0.receipt.changesMaterialGroups }),
               groups.map(\.record) != oldValue[.materials]?.materialGroups.map(\.record) {
                reconcileGroupHistory(groups.map(\.record))
            }
            let materials = results[.materials]?.items ?? []
            arrivals = materials.filter(InboxFilter.latest.matches)
            materialCounts = materials.reduce(into: [:]) { counts, item in
                if let path = item.materialFolder { counts[path, default: 0] += 1 }
            }
            invalidateSearchData()
            takeGroups = library == .footage ? TakeGroup.organize(items) : []
            updateList()
        }
    }
    private var arrivals = [Asset]()
    private(set) var materialCounts = [String: Int]()
    private(set) var batchItems = [Asset]()
    @Published var registration: RegistrationSession?
    @Published var paused: RegistrationSession?
    private(set) var revision = 0
    @Published private(set) var busy = false
    private(set) var catalog: Catalog?
    @Published private(set) var library: Library = .materials {
        didSet { invalidateSearchData(reset: true) }
    }
    private let durationReader = DurationReader()
    private(set) var durationRevision = 0
    private var durationsLoaded = false
    private var durations: [Int64: Double] = [:]
    var readingLengths: Bool { library != .footage && query.needsDuration && !durationsLoaded }

    private var searchFiles = [Int64: SearchFileInfo]()
    private var loadedSizes = false
    private var loadedDimensions = false
    private var tagOptions: SearchTags?

    var searchProgress: String? {
        if library == .footage { return nil }
        if readingLengths { return "長さを確認中…" }
        if query.needsDimensions && !loadedDimensions || query.needsBytes && !loadedSizes { return "サイズを確認中…" }
        return nil
    }

    func readSearchFiles(dimensions: Bool) async {
        guard library != .footage, !(dimensions ? loadedDimensions : loadedSizes) else { return }
        let generation = durationRevision
        let files = Dictionary(uniqueKeysWithValues: items.map { ($0.id, original($0)) })
        guard let info = try? await SearchFileInfo.read(files, dimensions: dimensions),
              !Task.isCancelled, generation == durationRevision else { return }
        searchFiles = info
        loadedSizes = true
        loadedDimensions = dimensions
        sidebarCounts = SidebarCounts(items, durations: durations, files: searchFiles, activeVersions: activeVersions)
        updateList()
    }

    func completions() -> [SearchCompletion] {
        query.completions(in: library) {
            if let tagOptions { return tagOptions }
            let options = SearchTags(items)
            tagOptions = options
            return options
        }
    }

    private func invalidateSearchData(reset: Bool = false) {
        pendingImageGroup = nil
        durationRevision += 1
        tagOptions = nil
        loadedSizes = false
        loadedDimensions = false
        searchFiles = [:]
        durationsLoaded = false
        if reset { durations = [:] }
        sidebarCounts = SidebarCounts(items, durations: durations, activeVersions: activeVersions)
    }

    func readDurations() async {
        guard !durationsLoaded, library != .footage else { return }
        let generation = durationRevision
        let files = Dictionary(uniqueKeysWithValues: items.map { ($0.id, original($0)) })
        guard let values = try? await durationReader.read(files),
              !Task.isCancelled, generation == durationRevision else { return }
        durations = values
        durationsLoaded = true
        sidebarCounts = SidebarCounts(items, durations: values, files: searchFiles, activeVersions: activeVersions)
        updateList()
    }

    private var sidebarCounts = SidebarCounts([])
    func sidebarCount(_ item: SideItem, book: SearchBook) -> Int {
        sidebarCounts.count(item, book: book)
    }
    @Published var query = LibraryQuery() {
        didSet {
            if query != oldValue { pendingImageGroup = nil }
            updateList()
        }
    }
    @Published private(set) var visible: [Asset] = []
    @Published private(set) var materialProjection: MaterialGroupProjection?
    private var expandedMaterialGroups = Set<UUID>()
    private var lastMaterialProjection: MaterialGroupProjection?
    @Published var materialGroupSession: MaterialGroupSession?
    @Published var scrollID: Int64?
    @Published var revealID: Int64?

    func move(_ action: KeyAction, columns: Int) {
        guard !visible.isEmpty, let delta = action.delta(columns: columns) else { return }
        let current = selectedRow?.id
        let index = visible.firstIndex(where: { $0.id == current })
        let next: Int
        if library == .footage, let index,
           let row = action.adjacentTake(from: index, columns: columns, groupSizes: query.sort == nil ? groups.map({ $0.items.count }) : [visible.count]) {
            next = row
        } else {
            next = min(visible.count - 1, max(0, index.map { $0 + delta } ?? 0))
        }
        selection.select(visible[next].id, in: visible, extend: action.extendsSelection)
        revealID = visible[next].id
    }
    private var pendingImageGroup: MaterialGroup?
    @Published var selection = AssetSelection() {
        didSet {
            pendingImageGroup = nil
            updateSelection()
        }
    }
    private(set) var chosen: [Asset] = []
    @Published var dragFailed = false
    @Published var dragFailureReason: String?
    @Published var enlarged: Asset?
    @Published var applicationOpenSession: ApplicationOpenSession?
    @Published private(set) var fileOpeningNotice: String?
    @Published var trashSession: TrashSession?
    @Published private(set) var lastTrashBatch: TrashRestoreBatch?
    @Published var restoreTrashSession: RestoreTrashSession?
    @Published private(set) var repeated = TagEdit()
    @Published private(set) var undoStack: [(receipt: EditReceipt, previous: TagEdit, label: String)] = []
    @Published var editMessage: String?
    private var editMessageIsFilenameTag = false
    var visibleEditMessage: String? {
        library == .materials || editMessageIsFilenameTag ? editMessage : nil
    }
    @Published var autoTagsOpen = false
    var canUndoFilenameTags: Bool { undoStack.last?.receipt.isFilenameTagEdit == true }
    var showsFilenameTagFeedback: Bool { (editMessageIsFilenameTag && editMessage != nil) || canUndoFilenameTags }
    var canUndoEdit: Bool {
        guard let last = undoStack.last else { return false }
        return library == .materials || last.receipt.isFilenameTagEdit
    }

    func openFilenameTags() {
        guard !busy, catalog != nil else { return }
        preview.stop()
        autoTagsOpen = true
    }

    func unregisterMissingMaterials(_ selected: [MissingMaterial]) async throws {
        guard let catalog, setup, draft == folders, !busy, !selected.isEmpty else { throw MissingMaterialError.stale }
        busy = true
        defer { busy = false }
        try await catalog.unregisterMissingMaterials(selected, confirmed: true)
        revision += 1
        let ids = Set(selected.map(\.id))
        results[.materials]?.removeUnregisteredMaterials(ids)
        removeMovedFromDraft(ids)
        do { results[.materials] = try await catalog.scan(.materials) }
        catch { setupError = "登録を解除しました。一覧の更新に失敗したため、再読み込みしてください。" }
    }

    func applyFilenameTags(_ plan: FilenameTagPreview) async throws {
        guard let catalog, !busy, autoTagsOpen else { throw FilenameTagError.stale }
        busy = true
        defer { busy = false }
        guard let receipt = try await catalog.applyFilenameTags(plan) else { return }
        remember(receipt, "\(receipt.count) 件に自動タグを追加")
        await refreshFilenameTagEdits()
    }

    private func refreshFilenameTagEdits() async {
        guard let catalog else { return }
        revision += 1
        for area in [Library.materials, .footage] where folders.configured(area) {
            do { results[area] = try await catalog.scan(area, analyzeFootage: area == library) }
            catch { errorMessage = "タグは変更しましたが一覧を再読み込みできませんでした。" }
        }
    }
    @Published var productionSession: ProductionSession?

    func saveProduction(_ session: ProductionSession, change: ProductionChange) async throws {
        guard !busy, let catalog, productionSession?.id == session.id, library == .materials,
              chosen.map(\.id) == session.targets.map(\.id) else { throw ProductionError.stale }
        busy = true
        defer { busy = false }
        try await catalog.changeProduction(session.targets, to: change, claims: session.claims)
        productionSession = nil
        busy = false
        await reload()
    }

    @Published var tags: TagSession?
    @Published var info: InfoSession?
    @Published var appearances: AppearanceSession?
    @Published var groupSession: GroupSession?
    @Published var workSession: WorkSession?
    @Published var reviewing = false
    @Published var destination = Platform.youtube
    @Published var historyWork: Int64?
    private struct Location {
        let library: Library
        let query: LibraryQuery
        let selection: AssetSelection
        let scroll: Int64?
        let active: [Int64: Int64]
        let historyWork: Int64?
        let expandedGroups: Set<UUID>
    }
    @Published private var trail = [Location]()
    var canGoBack: Bool { !trail.isEmpty }

    func openHistory(_ work: Asset?, review: Bool = false) {
        guard let work, work.work != nil, !busy else { return }
        preview.stop()
        reviewing = review
        let focus = review ? query.firstReview(in: work, preferred: version(for: work)?.id) : nil
        destination = focus?.platform ?? query.uncheckedPlatform ?? .youtube
        if let focus { activeVersions[work.id] = focus.version }
        historyWork = work.id
    }

    private func rememberLocation() {
        trail.append(Location(library: library, query: query, selection: selection, scroll: scrollID,
                              active: activeVersions, historyWork: historyWork, expandedGroups: expandedMaterialGroups))
    }

    func currentRegisteredDetails(_ previous: RegisteredMaterialDetails) -> RegisteredMaterialDetails? {
        guard !busy,
              let item = RegisteredMaterialDetails.individual(in: library, selection: selection,
                  visible: visible, projection: materialProjection) else { return nil }
        let current = RegisteredMaterialDetails(item)
        return current == previous ? current : nil
    }

    @discardableResult
    func followDetail(_ previous: RegisteredMaterialDetails, value: RegisteredMaterialDetails.Value) -> Bool {
        guard let current = currentRegisteredDetails(previous), let next = current.query(for: value) else { return false }
        if next != query {
            rememberLocation()
            preview.stop()
            query = next
            revealID = selectedRow?.id
        }
        return true
    }

    func followUsage(_ id: Int64) async {
        guard !busy, let catalog else { return }
        let previous = historyWork
        do {
            let current = try await catalog.currentUsageLibrary(asset: id)
            guard !busy, historyWork == previous else { return }
            guard let current else {
                errorMessage = "使用素材の現在の登録先を確認できません。フォルダの設定・接続を確認してください。"
                return
            }
            await follow(current, id: id)
        } catch {
            errorMessage = "使用素材の現在の登録先を確認できません。"
        }
    }

    func follow(_ area: Library, id: Int64, version: Int64? = nil) async {
        guard !busy else { return }
        rememberLocation()
        historyWork = nil
        await switchTo(area, following: true)
        if area == .materials, let group = materialProjection?.expansionForIndividual(id) {
            expandedMaterialGroups.insert(group)
            updateList()
        }
        guard visible.contains(where: { $0.id == id }) else {
            await goBack()
            errorMessage = "移動先の原本が見つかりません。登録先と接続を確認してください。"
            return
        }
        selection.select(id, in: visible)
        revealID = id
        showsDetails = true
        if let version { activeVersions[id] = version }
    }

    func goBack() async {
        guard !busy, let previous = trail.popLast() else { return }
        expandedMaterialGroups = previous.expandedGroups
        await switchTo(previous.library, following: true)
        activeVersions = previous.active
        query = previous.query
        var restored = previous.selection
        if searchProgress == nil { restored.reconcile(in: visible) }
        selection = restored
        scrollID = previous.scroll ?? selected?.id
        revealID = scrollID
        historyWork = previous.historyWork
    }

    func updateUsage(_ id: Int64, key: String?, action: UsageAction) async throws {
        guard let catalog, !busy else { throw CatalogError.unknownRecord }
        busy = true
        defer { busy = false }
        try await catalog.editUsage(id, replacing: key, action: action)
        results[.works] = try await catalog.scan(.works)
    }

    @Published var versionSession: VersionSession?
    @Published var activeVersions: [Int64: Int64] = [:] {
        didSet {
            if library == .works && oldValue != activeVersions {
                invalidateSearchData(reset: true)
                updateList()
            }
        }
    }

    func version(for item: Asset) -> WorkVersion? {
        item.activeVersion(preferred: activeVersions[item.id])
    }

    func original(_ item: Asset) -> URL { version(for: item)?.video ?? item.file }

    func saveVersion(_ session: VersionSession) async {
        guard versionSession === session, !busy, let catalog, let file = session.file else { return }
        busy = true
        session.saving = true
        defer { busy = false; session.saving = false }
        do {
            let id = try await catalog.saveVersion(work: session.work.id, video: file, name: session.name,
                                                   drt: session.timeline, editing: session.version?.id,
                                                   preserveTimeline: !session.timelineEdited)
            activeVersions[session.work.id] = id
            versionSession = nil
            busy = false
            await reload()
        } catch WorkError.duplicate { session.error = "登録済みの動画です。別の動画を選んでください。" }
        catch WorkError.invalidName { session.error = "版の名前を入力してください。" }
        catch WorkError.otherLibrary { session.error = "素材・撮影映像にある動画は選べません。" }
        catch VersionError.invalidTimeline { session.error = "素材・撮影映像の外にある完成版 DRT を選んでください。" }
        catch VersionError.duplicateTimeline { session.error = "ほかの版が同じ DRT を使っています。" }
        catch { session.error = "版を保存できません。ファイルの種類と場所を確認してください。" }
    }

    func editWork(_ item: Asset? = nil) {
        guard library == .works, !busy else { return }
        preview.stop()
        guard let file = item?.file ?? WorkSession.choose("完成動画を選択").first else { return }
        guard MediaType(file) == .video else { errorMessage = "完成動画を選んでください"; return }
        let known = item ?? items.first { $0.file.standardizedFileURL == file.standardizedFileURL }
        workSession = WorkSession(video: known?.file ?? file, item: known)
    }

    func saveWork(_ session: WorkSession) async {
        guard workSession === session, !busy, let catalog else { return }
        busy = true
        session.saving = true
        defer { busy = false; session.saving = false }
        do {
            let id = try await catalog.saveWork(video: session.video, info: session.info, editing: session.editing)
            workSession = nil
            busy = false
            await reload()
            if session.editing == nil { query = LibraryQuery() }
            if visible.contains(where: { $0.id == id }) {
                selection.select(id, in: visible)
                revealID = id
            }
        } catch WorkError.duplicate { session.error = "この動画は登録済みです。" }
        catch WorkError.invalidName { session.error = "作品名を入力してください。" }
        catch WorkError.invalidProject { session.error = "DRT は版の画面で指定してください。" }
        catch WorkError.otherLibrary { session.error = "素材と撮影映像は別の画面で管理しています。" }
        catch { session.error = "保存できません。動画の場所と接続を確認してください。" }
    }
    private(set) var takeGroups: [TakeGroup] = []
    private(set) var groups: [VisibleTakes] = []

    func saveGroup(_ session: GroupSession) async {
        guard session === groupSession, !busy, let catalog else { return }
        busy = true
        session.saving = true
        defer { busy = false; session.saving = false }
        do {
            try await catalog.updateGroup(session.group.items.map(\.id), label: session.label)
        } catch {
            session.error = "グループを保存できませんでした"
            return
        }
        groupSession = nil
        busy = false
        await reload()
    }

    func editInfo(focus: AssetField = .title, focusPosting: Bool = false) {
        guard !busy, !chosen.isEmpty else { return }
        preview.stop()
        if focus == .tags {
            tags = TagSession(chosen, among: items, materialGroupClaims: materialProjection?.claims(for: chosenRows))
        } else {
            info = InfoSession(chosen, focus: focus, focusPosting: focusPosting, materialGroupClaims: materialProjection?.claims(for: chosenRows))
        }
    }

    func remember(_ receipt: EditReceipt, _ label: String) {
        undoStack.append((receipt, repeated, label))
        if undoStack.count > 30 { undoStack.removeFirst() }
        editMessageIsFilenameTag = receipt.isFilenameTagEdit
        editMessage = label
    }

    private func reconcileGroupHistory(_ groups: [MaterialGroup], move: MaterialGroupFolderPlan? = nil) {
        let invalid = EditReceipt.invalidatedByGrouping(undoStack.map(\.receipt), groups: groups, move: move)
        guard !invalid.isEmpty else { return }
        if invalid.contains(undoStack.count - 1) { editMessage = nil }
        undoStack.remove(atOffsets: invalid)
    }

    var hasTagsToRepeat: Bool {
        guard !repeated.adding.isEmpty else { return false }
        return chosen.contains { asset in
            let tags = asset.tagList
            return repeated.adding.contains { !TagText.contains(tags, equivalentTo: $0) }
        }
    }

    func saveTags(_ session: TagSession? = nil) async {
        guard session === tags else { return }
        _ = await commitTags(session?.edit ?? repeated, to: session?.assets ?? chosen,
            claims: session?.materialGroupClaims ?? materialProjection?.claims(for: chosenRows), session: session)
    }

    var quickTagTarget: QuickTagTarget? {
        guard library == .materials, let projection = materialProjection, !chosen.isEmpty,
              selection.multiple || chosen.count > 1 || containsCollapsedGroup else { return nil }
        return QuickTagTarget(assets: chosen, claims: projection.claims(for: chosenRows))
    }

    func addQuickTags(_ names: [String], to target: QuickTagTarget) async -> Bool {
        guard !names.isEmpty, target == quickTagTarget, tags == nil, info == nil else { return false }
        let choices = TagChoices(target.assets, among: items)
        var edit = TagEdit()
        edit.addTags(names.map(choices.canonical))
        return await commitTags(edit, to: target.assets, claims: target.claims)
    }

    private func commitTags(_ edit: TagEdit, to assets: [Asset], claims: MaterialGroupClaims?,
                            session: TagSession? = nil) async -> Bool {
        guard let catalog, !busy, library == .materials else { return false }
        busy = true
        defer { busy = false }
        do {
            guard let receipt = try await catalog.applyTags(edit, to: assets, materialGroupClaims: claims) else {
                editMessageIsFilenameTag = false
                editMessage = "すべてのタグが付いています"
                return true
            }
            let label = edit.removing.isEmpty && edit.adding.count == 1
                ? "\(receipt.count) 件に「\(edit.adding[0])」を追加" : "\(receipt.count) 件のタグを変更"
            remember(receipt, label)
            repeated = edit.additionsOnly
            tags = nil
            busy = false
            await reload()
            return true
        } catch {
            let error = "保存できませんでした。最新の一覧からやり直してください。"
            if let session { session.error = error } else { editMessageIsFilenameTag = false; editMessage = error }
            return false
        }
    }

    func undoEdit() async {
        guard canUndoEdit, let last = undoStack.last, let catalog, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await catalog.undoEdit(last.receipt)
            undoStack.removeLast()
            if last.receipt.changesMaterialGroups {
                var next = selection; next.selectGroup([]); selection = next; preview.stop()
            }
            repeated = last.previous
            editMessageIsFilenameTag = last.receipt.isFilenameTagEdit
            editMessage = "取り消しました · " + (last.label.components(separatedBy: " · ").first ?? last.label)
            if last.receipt.isFilenameTagEdit { await refreshFilenameTagEdits() }
            else { busy = false; await reload() }
        } catch {
            editMessageIsFilenameTag = last.receipt.isFilenameTagEdit
            editMessage = "記録が変わったか、取り消せませんでした"
        }
    }

    func saveInfo(_ session: InfoSession, onClose: (() -> Void)? = nil) async {
        guard (session === info || onClose != nil), !busy, !session.invalidTags, let catalog else { return }
        session.saving = true
        busy = true
        defer { busy = false; session.saving = false }
        do {
            let changes = session.changes
            if let receipt = try await catalog.applyInfo(changes, posting: session.postingChanges, publication: session.publication, materialGroupClaims: session.materialGroupClaims), !session.shoot {
                remember(receipt, "\(receipt.count) 件の素材情報を変更")
                if changes.contains(where: { $0.fields[.tags] != nil }) { repeated = TagEdit() }
            }
            if let onClose { onClose() } else { info = nil }
        } catch PostError.stale {
            session.error = "使用素材または版が変わりました。キャンセルして改めて選択してください。"
            return
        } catch PostingError.id {
            session.error = "ニコニコ作品IDは空白やカンマを含まない1件のIDを入力してください。"
            return
        } catch InfoError.source {
            session.error = "認証情報を含まない公開ページの URL を入力してください。"
            return
        } catch InfoError.date {
            session.error = "入手日は 2026-04-01 の形式で入力してください。"
            return
        } catch {
            session.error = "保存できませんでした。入力を残しています。"
            return
        }
        busy = false
        await reload()
    }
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
        let previous = materialProjection ?? (library == .materials ? lastMaterialProjection : nil)
        let priorRows = selection.items(in: visible.isEmpty ? previous?.rows ?? visible : visible)
        if searchProgress == nil && library == .materials {
            let projection = MaterialGroupProjection(items: items, groups: results[.materials]?.materialGroups ?? [],
                query: query, expanded: expandedMaterialGroups, durations: durations, files: searchFiles)
            materialProjection = projection
            lastMaterialProjection = projection
            visible = projection.rows
            // 折りたたみ中も、代表の代わりに検索に一致した新着の原本を選ぶ。
            batchItems = arrivals.filter {
                (query.filtersInbox || $0.arrival?.notify == true) && projection.matching.contains($0.id)
            }
            // 同じ折りたたみグループの代表が復元・変更されたときは選択した組を保持する。
            if let previous {
                var changed = false
                let remapped = priorRows.compactMap { old -> Asset? in
                    if previous.collapsed[old.id] != nil, let group = previous.memberships[old.id]?.record {
                        // Finder からの自動追加で選択済みの一括操作の対象を広げない。
                        guard let new = projection.headers.first(where: { $0.value.record.id == group.id &&
                            $0.value.record.members == group.members && !projection.expanded.contains(group.id) })?.key
                        else { changed = true; return nil }
                        if new != old.id { changed = true }
                        return visible.first { $0.id == new }
                    }
                    if projection.collapsed[old.id] != nil { changed = true; return nil }
                    return old
                }
                if changed { var next = selection; next.selectGroup(remapped); selection = next }
            }
        } else {
            materialProjection = nil
            visible = searchProgress == nil ? query.results(in: items, durations: durations, files: searchFiles, activeVersions: activeVersions) : []
            batchItems = []
        }
        groups = []
        if library == .footage && query.sort == nil {
            let ids = Set(visible.map(\.id))
            groups = takeGroups.compactMap { group in
                let filtered = group.items.filter { ids.contains($0.id) }
                return filtered.isEmpty ? nil : VisibleTakes(group: group, items: filtered)
            }
        }
        var next = selection
        // 長さなどを読み込み中の仮の空一覧では選択を落とさない。
        if searchProgress == nil, next.reconcile(in: visible) { selection = next }
        else { updateSelection() }
        if let group = pendingImageGroup, searchProgress == nil {
            pendingImageGroup = nil
            _ = selectCreatedGroup(group)
        }
    }

    var chosenRows: [Asset] { selection.items(in: visible) }
    var selectedRow: Asset? { selection.primary(in: chosenRows) }
    var containsCollapsedGroup: Bool { chosenRows.contains { materialProjection?.collapsed[$0.id] != nil } }
    func operationTargets(_ row: Asset? = nil, dragging: Bool = false) -> [Asset] {
        selection.operationTargets(from: row, in: visible, projection: materialProjection, dragging: dragging)
    }

    func openMaterialGroup(_ group: MaterialGroupSnapshot) {
        guard !busy, library == .materials, materialProjection?.groups.contains(group) == true else { return }
        preview.stop()
        materialGroupSession = MaterialGroupSession(edit: group)
    }

    func beginMaterialGroup(_ action: FileContextAction, request: BodyFileContext) {
        guard !busy, materialGroupSession == nil, library == .materials, let projection = materialProjection,
              request.actions.contains(action), fileContextTargets(request) != nil else { return }
        let rows = request.rowIDs.compactMap { id in visible.first { $0.id == id } }
        guard rows.count == request.rowIDs.count else { return }
        switch action {
        case .createGroup where projection.canCreate(rows):
            materialGroupSession = MaterialGroupSession(create: rows)
        case .addToGroup:
            let destinations = projection.addDestinations(rows)
            guard !destinations.isEmpty else { return }
            materialGroupSession = MaterialGroupSession(add: rows, destinations: destinations)
        case .manageGroup, .removeFromGroup, .dissolveGroup:
            guard let intent = request.materialGroupIntent(for: action, projection: projection) else { return }
            switch intent {
            case .settings(let group):
                materialGroupSession = MaterialGroupSession(edit: group)
            case .immediate(let edit):
                guard let catalog else { return }
                preview.stop()
                busy = true
                Task {
                    defer { busy = false }
                    do {
                        let receipt = try await catalog.applyMaterialGroupImmediateEdit(edit)
                        await finishMaterialGroupMutation(receipt, label: edit.dissolve ? "素材グループを解除" : "素材をグループから外す")
                    } catch {
                        reportFileActionError("素材グループが変わったか、解除を保存できませんでした。再読み込みして選び直してください。")
                    }
                }
                return
            }
        default: break
        }
        preview.stop()
    }

    var quickGroupImages: [Asset] {
        guard library == .materials, query.type == .image, chosen.count > 1,
              let projection = materialProjection, projection.canCreate(chosen),
              chosen.allSatisfy({ !originalUnavailable($0) }) else { return [] }
        return chosen
    }

    func groupImages(_ images: [Asset], representative: Int64) async -> Bool {
        guard !busy, let catalog, images.contains(where: { $0.id == representative }),
              images == quickGroupImages, materialGroupSession == nil else { return false }
        let ids = images.map(\.id)
        let originalQuery = query
        preview.stop()
        busy = true
        defer { busy = false }
        do {
            let receipt = try await catalog.createMaterialGroup(members: ids, representative: representative)
            await finishMaterialGroupMutation(receipt, label: "\(ids.count) 枚をグループ化")
            guard library == .materials, query == originalQuery, errorMessage == nil,
                  let group = results[.materials]?.materialGroups.first(where: {
                      $0.record.representative == representative && $0.record.members == ids
                  })?.record else { return false }
            // サイズ・寸法・長さの再取得中は既存の検索処理に任せ、一覧の確定時だけ再選択する。
            if searchProgress != nil {
                pendingImageGroup = group
                return true
            }
            return selectCreatedGroup(group)
        } catch {
            reportFileActionError("グループを作成できませんでした。再読み込みして選び直してください。")
            return false
        }
    }

    private func selectCreatedGroup(_ group: MaterialGroup) -> Bool {
        let id = group.representative
        guard chosenRows.isEmpty, let projection = materialProjection,
              projection.headers[id]?.record == group, let hits = projection.collapsed[id],
              Set(hits.map(\.id)) == Set(group.members) else { return false }
        selection.select(id, in: visible)
        revealID = id
        return true
    }

    func saveMaterialGroup(_ session: MaterialGroupSession, dissolve: Bool = false, listOnly: Bool = false) async {
        guard materialGroupSession === session, session.folderPlan == nil, !busy, !session.saving, let catalog else { return }
        busy = true; session.saving = true
        session.error = nil
        defer { busy = false; session.saving = false }
        do {
            if !dissolve && !listOnly && session.needsFolder {
                session.folderPlan = try await session.prepareFolder(using: catalog)
                return
            }
            let receipt: EditReceipt?
            switch session.mode {
            case .create:
                guard let representative = session.representative else { throw MaterialGroupError.invalid }
                receipt = try await catalog.createMaterialGroup(members: session.selected.map(\.id),
                                                               representative: representative, name: session.name)
            case .add:
                guard let group = session.destinations.first(where: { $0.record.id == session.destination }) else { throw MaterialGroupError.invalid }
                receipt = try await catalog.editMaterialGroup(group.record, adding: session.selected.map(\.id))
            case .edit:
                guard let group = session.expected else { throw MaterialGroupError.invalid }
                let representative = session.representative == group.record.representative || session.representative.map(session.removing.contains) == true
                    ? nil : session.representative
                if dissolve {
                    receipt = try await catalog.editMaterialGroup(group.record, dissolve: true)
                } else {
                    receipt = try await catalog.editMaterialGroup(group.record, removing: session.removing,
                        name: session.name, representative: representative)
                }
            }
            materialGroupSession = nil
            await finishMaterialGroupMutation(receipt, label: "素材グループを変更")
        } catch let error as GroupFolderError {
            session.error = error.localizedDescription
        } catch MaterialGroupError.alreadyGrouped {
            session.error = "既存のグループに所属する素材があります。先にその所属を解除してください。"
        } catch MaterialGroupError.mixedKinds {
            session.error = "異なる素材種別は同じグループにできません。"
        } catch {
            session.error = "素材グループが変わったか、対象を確認できません。キャンセルして選び直してください。"
        }
    }

    func confirmGroupFolder(_ session: MaterialGroupSession, plan: MaterialGroupFolderPlan) async {
        guard materialGroupSession === session, session.folderPlan == plan, !busy, !session.saving,
              library == .materials, let catalog else { return }
        busy = true; session.saving = true
        defer { busy = false; session.saving = false }
        do {
            let remaining = try await catalog.moveToGroupFolder(plan)
            materialGroupSession = nil
            reconcileGroupHistory(results[.materials]?.materialGroups.map(\.record) ?? [], move: plan)
            selection.selectGroup([])
            preview.stop()
            // 再走査に失敗しても移動前のパスをドラッグやファイル操作に使わせない。
            results[.materials] = nil
            busy = false
            await reload()
            intakeNotice = remaining.isEmpty
                ? "「\(plan.group.name)」に \(plan.sources.count) ファイルを移動しました"
                : "移動先に保存しました。元の場所にも残ったファイルを確認してください。 " +
                    remaining.map(\.lastPathComponent).joined(separator: "、")
        } catch {
            session.folderPlan = nil
            session.error = (error as? GroupFolderError)?.localizedDescription
                ?? "移動できませんでした。元のファイルを残しました。空き容量やアクセス権を確認してください。"
        }
    }

    private func finishMaterialGroupMutation(_ receipt: EditReceipt?, label: String) async {
        if let receipt {
            remember(receipt, label)
            // 所属変更で選択していた行が組全体へ拡大されないよう、一度明示選択を外す。
            var next = selection
            next.selectGroup([])
            selection = next
        }
        busy = false
        await reload()
    }

    func toggleMaterialGroup(_ group: MaterialGroupSnapshot) {
        guard !busy, library == .materials, group.active.count > 1,
              materialProjection?.groups.contains(group) == true else { return }
        // 組を開閉しただけで、選択中の個別素材を組全体へ広げない。
        let ids = Set(group.record.members)
        if chosenRows.contains(where: { ids.contains($0.id) }) {
            var next = selection
            next.removeRows(ids, in: visible)
            selection = next
        }
        if !expandedMaterialGroups.insert(group.record.id).inserted { expandedMaterialGroups.remove(group.record.id) }
        updateList()
        preview.stop()
    }

    private func updateSelection() {
        chosen = operationTargets()
        preview.keepOnly(selectedRow.flatMap { originalUnavailable($0) ? nil : original($0) })
        dragFailed = false
        dragFailureReason = nil
    }

    func reportFileActionError(_ message: String?) { errorMessage = message }
    func dismissFileOpeningNotice() { fileOpeningNotice = nil }

    func executeFileOpening(_ plan: FileOpeningPlan, mode: FileOpeningMode, materialGroupClaims: MaterialGroupClaims? = nil, validate: () -> Bool) async {
        guard !busy, validate() else {
            reportFileActionError("表示中の原本または関連が変わりました。改めて確認してください。")
            return
        }
        if let materialGroupClaims {
            guard let catalog else { return }
            do { try await catalog.verifyMaterialGroupClaims(materialGroupClaims) }
            catch { reportFileActionError("素材グループの所属が変わりました。再読み込みして確認してください。"); return }
            guard !busy, validate() else { return }
        }
        busy = true
        defer { busy = false }
        let report = await plan.perform(mode, using: MacFileOpeningWorkspace())
        if report.failures.isEmpty { fileOpeningNotice = nil }
        else {
            let prefix = mode == .finder ? "Finder への表示依頼" : "アプリで開く"
            // 外部アプリから戻って自動再読み込みされても、部分失敗を見落とさない。
            fileOpeningNotice = "\(prefix)：\(report.succeeded)/\(report.results.count) 件。 " +
                report.failures.map { $0.file.lastPathComponent + "：" + ($0.error ?? "") }.joined(separator: "／")
        }
    }


    var canPrepareTrash: Bool {
        !busy && trashSession == nil && restoreTrashSession == nil && catalog != nil &&
            TrashSelection(library: library, selection: selection, visible: visible, activeVersions: activeVersions, projection: materialProjection) != nil
    }

    func prepareSelectedTrash() async {
        guard canPrepareTrash, let catalog,
              let request = TrashSelection(library: library, selection: selection, visible: visible, activeVersions: activeVersions, projection: materialProjection) else { return }
        busy = true
        defer { busy = false }
        do {
            let plan = try await catalog.prepareTrash(request.targets, materialGroupClaims: request.materialGroupClaims)
            guard request == TrashSelection(library: library, selection: selection, visible: visible, activeVersions: activeVersions, projection: materialProjection),
                  request.matchesPlan(plan) else {
                errorMessage = "選択した原本が変わりました。改めて確認してください。"
                return
            }
            trashSession = TrashSession(request: request, plan: plan)
        } catch { errorMessage = "ゴミ箱への移動対象を確認できませんでした。" }
    }

    func changeTrashScope(_ session: TrashSession, to scope: TrashScope) async {
        guard !busy, trashSession === session, !session.executing, session.refresh == nil,
              session.request.canChooseWholeWork, session.request.scope != scope, let catalog,
              session.request == TrashSelection(library: library, selection: selection, visible: visible,
                                                activeVersions: activeVersions, scope: session.request.scope, projection: materialProjection),
              let request = TrashSelection(library: library, selection: selection, visible: visible,
                                           activeVersions: activeVersions, scope: scope, projection: materialProjection) else { return }
        busy = true
        session.executing = true
        defer { busy = false; session.executing = false }
        do {
            let plan = try await catalog.prepareTrash(request.targets, materialGroupClaims: request.materialGroupClaims)
            guard request == TrashSelection(library: library, selection: selection, visible: visible,
                                            activeVersions: activeVersions, scope: scope, projection: materialProjection),
                  request.matchesPlan(plan) else { throw CatalogError.invalidRow }
            session.request = request
            session.plan = plan
            session.error = nil
        } catch { session.error = "対象範囲を確認できませんでした。キャンセルして改めて確認してください。" }
    }

    func confirmTrash(_ session: TrashSession) async {
        guard !busy, trashSession === session, !session.executing, session.refresh == nil,
              session.error == nil, session.plan.canExecute, let catalog else { return }
        guard session.request == TrashSelection(library: library, selection: selection, visible: visible, activeVersions: activeVersions, scope: session.request.scope, projection: materialProjection) else {
            session.error = "表示中の選択が変わりました。キャンセルして改めて確認してください。"
            return
        }
        // 確定した時点で再生・画像プレビューを外してから、共通処理を呼ぶ。
        preview.stop()
        enlarged = nil
        busy = true
        session.executing = true
        defer { busy = false; session.executing = false }
        do {
            let refresh = try await catalog.executeTrashAndScan(session.plan, in: session.request.library, confirmed: true)
            let moved = refresh.result.movedAssetIDs(in: session.plan)
            lastTrashBatch = try? await catalog.lastTrashRestoreBatch()
            revision += 1
            if let scan = refresh.scan {
                results[session.request.library] = scan
            } else if var snapshot = results[session.request.library] {
                snapshot.removeMovedBodies(refresh.result, plan: session.plan)
                results[session.request.library] = snapshot
            }
            if session.request.library == .materials, !moved.isEmpty { removeMovedFromDraft(moved) }
            session.refresh = refresh
            errorMessage = refresh.refreshError
        } catch { session.error = "ゴミ箱への移動処理を開始できませんでした。接続と台帳を確認してください。" }
    }

    var canRestoreTrash: Bool {
        !busy && trashSession == nil && restoreTrashSession == nil && catalog != nil && lastTrashBatch != nil
    }

    func prepareRestoreTrash() async {
        guard canRestoreTrash, let catalog else { return }
        busy = true
        defer { busy = false }
        do {
            if let plan = try await catalog.prepareTrashRestore() {
                restoreTrashSession = RestoreTrashSession(plan: plan)
            } else {
                lastTrashBatch = nil
                errorMessage = "戻せる直前の移動記録がありません。"
            }
        } catch { errorMessage = "直前の移動記録を確認できませんでした。" }
    }

    func confirmRestoreTrash(_ session: RestoreTrashSession) async {
        guard !busy, restoreTrashSession === session, !session.executing, session.refresh == nil,
              session.plan.canExecute, let catalog else { return }
        preview.stop()
        enlarged = nil
        busy = true
        session.executing = true
        defer { busy = false; session.executing = false }
        do {
            let refresh = try await catalog.restoreTrashAndScan(session.plan, confirmed: true)
            revision += 1
            for (area, scan) in refresh.scans { results[area] = scan }
            lastTrashBatch = try? await catalog.lastTrashRestoreBatch()
            session.refresh = refresh
            errorMessage = refresh.refreshErrors.isEmpty ? nil : "一部の画面を再読み込みできませんでした。接続を確認してください。"
        } catch {
            lastTrashBatch = try? await catalog.lastTrashRestoreBatch()
            session.error = "復元を開始できませんでした。接続と台帳を確認してください。"
        }
    }

    private func removeMovedFromDraft(_ moved: Set<Int64>) {
        guard let paused else { return }
        let remaining = paused.assets.filter { !moved.contains($0.id) }
        guard !remaining.isEmpty else { self.paused = nil; return }
        self.paused = refreshedDraft(paused, items: remaining)
    }

    private func refreshedDraft(_ previous: RegistrationSession, items: [Asset]) -> RegistrationSession {
        let draft = RegistrationSession(items, among: results[.materials]?.items ?? [], root: folders.paths[.materials])
        draft.form = previous.form
        draft.selection = previous.selection.keeping(draft.assets)
        draft.newTag = previous.newTag
        draft.cursor = min(previous.cursor, max(0, draft.assets.count - 1))
        draft.editing = previous.editing
        draft.recent = previous.recent
        draft.recentTags = previous.recentTags
        return draft
    }

    func toggleMultipleSelection() {
        var next = selection
        next.setMultiple(!next.multiple, in: visible)
        preview.stop()
        selection = next
    }

    func removeSelection(_ id: Int64) {
        selection.remove(id, in: visible)
    }

    func originalUnavailable(_ item: Asset) -> Bool {
        if materialProjection?.isUnavailable(item) == true { return true }
        return item.library != .works && results[item.library]?.isReady(item) != true
    }

    func canReadOriginal(_ item: Asset) -> Bool {
        !originalUnavailable(item) &&
            (item.library == .footage ? OriginalFiles.readableCanonical(original(item)) : OriginalFiles.readable(original(item)))
    }

    func activateRow(_ id: Int64, compact: Bool, extend: Bool = false, toggle: Bool = false) {
        guard trashSession == nil, restoreTrashSession == nil, visible.contains(where: { $0.id == id }) else { return }
        var next = selection
        if let row = visible.first(where: { $0.id == id }), originalUnavailable(row) || (row.library == .footage && !canReadOriginal(row)) {
            next.select(id, in: visible, extend: extend, toggle: toggle || (next.multiple && !extend))
            preview.stop()
        } else {
            preview.activateRow(id, in: visible, selection: &next, compact: compact, extend: extend,
                                toggle: toggle, original: original)
        }
        selection = next
    }

    func toggleRejected() async {
        guard library == .footage, !busy, let catalog, let selected,
              chosen.count == 1, selected.take != nil, MediaType(selected.file) == .video else { return }
        busy = true
        defer { busy = false }
        do {
            let mark = try await catalog.toggleRejected(id: selected.id)
            results[.footage]?.setRejected(mark, id: selected.id)
            errorMessage = nil
        } catch { errorMessage = "NG の変更を保存できませんでした" }
    }

    var canToggleFavorite: Bool { !busy && !chosen.isEmpty && (library == .materials || chosen.count == 1) }

    func toggleFavorite() async {
        guard canToggleFavorite, let catalog else { return }
        busy = true
        defer { busy = false }
        do {
            if library == .materials {
                let targets = chosen
                try await catalog.setMaterialFavorites(targets, value: !targets.allSatisfy(\.favorite), materialGroupClaims: materialProjection?.claims(for: chosenRows))
                results[.materials] = try await catalog.scan(.materials)
            } else if chosen.count == 1, let selected {
                let value = try await catalog.toggleFavorite(id: selected.id)
                results[selected.library]?.setFavorite(value, id: selected.id)
            }
            errorMessage = nil
        } catch { errorMessage = "お気に入りの変更を保存できませんでした" }
    }
    var selected: Asset? { selection.primary(in: chosen) }

    func togglePlayback() {
        guard trashSession == nil, restoreTrashSession == nil, !selection.multiple, let selected = selectedRow, !originalUnavailable(selected),
              (selected.library != .footage || canReadOriginal(selected)), [.audio, .video].contains(MediaType(selected.file)) else { return }
        preview.toggle(original(selected))
    }

    func enlargeSelection() {
        // ショートカットの登録時から選択が変わっている場合がある。
        guard trashSession == nil, restoreTrashSession == nil, !selection.multiple, let selected = selectedRow, !originalUnavailable(selected),
              (selected.library != .footage || canReadOriginal(selected)), MediaType(selected.file) == .image else { return }
        enlarged = selected
    }

    func switchTo(_ next: Library, following: Bool = false) async {
        guard !busy else { return }
        if !following { trail.removeAll() }
        if library != next {
            preview.stop()
            visible = []
            materialProjection = nil
            lastMaterialProjection = nil
            groups = []
        }
        library = next
        intakeNotice = nil
        selection = AssetSelection()
        query = LibraryQuery()
        await reload()
    }

    func copySpeech(_ item: Asset) async {
        guard !busy, let catalog, library == .materials, chosen.count == 1,
              selected?.id == item.id, selected?.speech == item.speech else { return }
        busy = true
        defer { busy = false }
        do {
            let verified = try await catalog.verifiedSpeech(from: item)
            // 選択変更後に以前の本文をコピーしない。
            guard chosen.count == 1, selected?.id == item.id, selected?.speech == item.speech else { return }
            guard let verified else {
                revision += 1
                results[.materials] = try await catalog.scan(.materials)
                errorMessage = "セリフが変更されたか読み取れません。最新の本文を確認してください。"
                return
            }
            if verified.copy(to: .general) { errorMessage = nil }
            else { errorMessage = "セリフをコピーできませんでした。" }
        } catch {
            errorMessage = "セリフを取得できませんでした。"
        }
    }

    func changeCompanion(for item: Asset, role: CompanionRole, choice: CompanionChoice) async {
        guard let catalog, !busy, library == item.library, library != .works,
              chosen.count == 1, selected?.id == item.id else { return }
        busy = true
        defer { busy = false }
        do {
            results[library] = try await catalog.setCompanion(id: item.id, in: library, role: role, choice: choice)
            errorMessage = nil
        } catch CompanionError.alreadyAssigned {
            errorMessage = "この付属は別の本体に指定されています。先にそちらの関連を外してください。"
        } catch {
            errorMessage = "関連を保存できませんでした。接続と最新のファイルを確認してください。"
        }
    }

    func reload(checkExports: Bool = true) async {
        guard let catalog, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            revision += 1
            results[library] = try await catalog.scan(library)
            if library == .footage, photoWatchUnavailable, results[.footage]?.state(for: .photos) == .ready {
                photoWatchUnavailable = !photoWatch.observeRoot(folders, root: .photos) { [weak self] in
                    self?.scheduleRescan(.footage)
                }
            }
            lastTrashBatch = try? await catalog.lastTrashRestoreBatch()
            if library == .works && checkExports { scheduleExports() }
            errorMessage = nil
        } catch let error as FilenameTagError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = "フォルダを読み込めませんでした"
        }
    }

    func open() async {
        if catalog != nil {
            observe()
            await reload()
            return
        }
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let database = try Catalog(locations: locations)
            folders = try await database.folders()
            draft = folders
            catalog = database
            observe()
            errorMessage = nil
            results[.materials] = try await database.scan(.materials)
            lastTrashBatch = try? await database.lastTrashRestoreBatch()
        } catch let error as FilenameTagError {
            errorMessage = error.localizedDescription
        } catch {
            errorMessage = "台帳またはフォルダ設定を読み込めませんでした。保存先を確認してください。"
        }
    }

    private func observe() {
        rescan?.cancel()
        watchUnavailable = !watch.observe(folders) { [weak self] in self?.scheduleRescan(.materials) }
        footageWatchUnavailable = !footageWatch.observe(folders, library: .footage) { [weak self] in
            self?.scheduleRescan(.footage)
        }
        photoWatchUnavailable = !photoWatch.observeRoot(folders, root: .photos) { [weak self] in
            self?.scheduleRescan(.footage)
        }
        workWatchUnavailable = !workWatch.observe(folders, library: .works) { [weak self] in self?.scheduleExports() }
        exportReport = ExportReport()
        exportError = false
        scheduleExports()
    }

    private func scheduleExports() {
        detection?.cancel()
        guard catalog != nil else { return }
        detection = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(550))
                guard let self, let catalog = self.catalog else { return }
                let report = try await catalog.detectExports()
                try await catalog.refreshUsage()
                try Task.checkCancellation()
                self.exportReport = report
                self.exportError = false
                if report.retry { self.scheduleExports(); return }
                while self.busy { try await Task.sleep(for: .milliseconds(150)) }
                try Task.checkCancellation()
                if self.library == .works {
                    await self.reload(checkExports: false)
                } else if let visibleScan = self.results[self.library] {
                    // 素材の原本や撮影メタデータを走査し直さずに、逆引きと保存した検索を更新する。
                    self.busy = true
                    defer { self.busy = false }
                    let updated = try await catalog.addingAppearances(visibleScan)
                    try Task.checkCancellation()
                    if updated.items != visibleScan.items { self.results[self.library] = updated }
                }
            } catch {
                if !Task.isCancelled { self?.exportError = true }
            }
        }
    }

    func stopObserving() {
        rescan?.cancel()
        detection?.cancel()
        _ = workWatch.observe(LibraryFolders(), library: .works) {}
        _ = watch.observe(LibraryFolders()) {}
        _ = footageWatch.observe(LibraryFolders(), library: .footage) {}
        _ = photoWatch.observeRoot(LibraryFolders(), root: .photos) {}
    }

    private func scheduleRescan(_ observed: Library) {
        // 表示中の画面だけを再走査する。別画面の通知は予約を取り消さない。
        guard library == observed else { return }
        rescan?.cancel()
        rescan = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled, let self, self.library == observed else { return }
            if self.busy { self.scheduleRescan(observed); return }
            await self.reload()
        }
    }

    func openIntake() {
        guard !busy else { return }
        guard let path = folders.paths[.materials] else { setup = true; return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "追加"
        panel.message = "素材フォルダの外からはコピーします。元のファイルは残ります。"
        if panel.runModal() == .OK { receive(panel.urls) }
    }

    func receive(_ files: [URL]) {
        guard !busy, let catalog else { return }
        guard folders.paths[.materials] != nil else { setup = true; return }
        busy = true
        preview.stop()
        intakeNotice = nil
        Task {
            var copied = 0, existing = 0
            let entries: [IntakeEntry]
            do { entries = try await catalog.prepareIntake(files) }
            catch {
                busy = false
                errorMessage = "取り込み対象を確認できませんでした。"
                return
            }
            batch: for entry in entries {
                let file = entry.original
                let include: Bool
                if let audio = entry.audio, !audio.candidates.isEmpty {
                    guard let choice = chooseAudioIntake(audio) else { break batch }
                    switch choice {
                    case .include: include = true
                    case .bodyOnly: include = false
                    case .skip: continue batch
                    }
                } else { include = false }
                do {
                    switch try await catalog.accept(entry, includeCompanions: include) {
                    case .existing: existing += 1
                    case .copied: copied += 1
                    case .collision:
                        if !skip(file, reason: "同じ名前の項目、または組み合わせの競合があります。上書きや混在はしません。") { break batch }
                    }
                } catch {
                    let message: String
                    switch error {
                    case IntakeError.separateLibrary: message = "撮影映像や作品のファイルは素材にコピーしません。"
                    case IntakeError.recursiveCopy: message = "登録先を含むフォルダは追加できません。"
                    case IntakeError.unsupported: message = "この種類のファイルやリンクは対象外です。"
                    case IntakeError.changed: message = "取り込み元またはコピー先が変わりました。選び直してください。"
                    case IntakeError.ambiguousCompanions: message = "付属の組み合わせを確定できません。"
                    case IntakeError.rollbackIncomplete: message = "途中でコピー先が変わり、追加した項目の一部を取り消せませんでした。取り込みは中止します。"
                    case IntakeError.invalidDestination: message = "コピー先の素材フォルダを設定し直してください。"
                    case let failure as POSIXError where failure.code == .ENOTSUP || failure.code == .EOPNOTSUPP:
                        message = "この保存先ではコピーに必要な操作がサポートされていません。"
                    default: message = "コピーできません。\(error.localizedDescription)"
                    }
                    if error is CancellationError || (error as? IntakeError) == .rollbackIncomplete {
                        let alert = NSAlert()
                        alert.messageText = file.lastPathComponent
                        alert.informativeText = message
                        alert.addButton(withTitle: "中止")
                        alert.runModal()
                        break batch
                    }
                    if !skip(file, reason: message) { break batch }
                }
            }
            intakeNotice = "素材にコピー \(copied) 件 ・ 登録先にあり \(existing) 件"
            // 表示中のタブは維持し、取り込み先の走査で新着・自動タグを反映する。
            if library == .materials {
                busy = false
                await reload()
            } else {
                defer { busy = false }
                do {
                    results[.materials] = try await catalog.scan(.materials)
                    errorMessage = nil
                } catch {
                    errorMessage = "素材の再読み込みに失敗しました。\(error.localizedDescription)"
                }
            }
        }
    }

    private enum AudioIntakeChoice { case include, bodyOnly, skip }

    private func chooseAudioIntake(_ audio: AudioIntakePreview) -> AudioIntakeChoice? {
        let panel = NSAlert()
        panel.messageText = "音声を取り込む： " + audio.body.lastPathComponent
        let files = ([audio.body] + audio.candidates).map(\.lastPathComponent).joined(separator: "\n")
        panel.informativeText = (audio.needsReview
            ? "付属の候補 \(audio.candidates.count) ファイルの組み合わせを確定できません。音声だけを取り込むか、この組をスキップできます。"
            : "付属ファイルも含めると \(audio.fileCount) ファイル、音声だけなら 1 ファイルを取り込みます。")
            + "\n\n" + files + "\n\n元のファイルは残ります。"
        if !audio.needsReview { panel.addButton(withTitle: "付属込み（\(audio.fileCount) ファイル）") }
        panel.addButton(withTitle: "音声のみ（1 ファイル）")
        panel.addButton(withTitle: "この組をスキップ")
        panel.addButton(withTitle: "ここで中止")
        let result = panel.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        if !audio.needsReview && result == 0 { return .include }
        let choice = result - (audio.needsReview ? 0 : 1)
        if choice == 0 { return .bodyOnly }
        if choice == 1 { return .skip }
        return nil
    }

    private func skip(_ file: URL, reason: String) -> Bool {
        let panel = NSAlert()
        panel.messageText = file.lastPathComponent
        panel.informativeText = reason + "\n完了済みの項目はそのまま残ります。"
        panel.addButton(withTitle: "この項目をスキップ")
        panel.addButton(withTitle: "ここで中止")
        return panel.runModal() == .alertFirstButtonReturn
    }

    func beginRegistration(resume: Bool = false) {
        guard !busy, library == .materials, registration == nil else { return }
        preview.stop()
        if resume, let paused {
            let current = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
            let refreshed = paused.assets.compactMap { current[$0.id] }
            guard !refreshed.isEmpty else { self.paused = nil; return }
            registration = refreshedDraft(paused, items: refreshed)
            self.paused = nil
        } else if !batchItems.isEmpty {
            registration = RegistrationSession(batchItems, among: items, root: folders.paths[.materials])
        }
    }

    func postponeRegistration() {
        guard let registration, !registration.saving else { return }
        paused = registration
        self.registration = nil
    }

    func saveRegistration(_ session: RegistrationSession) async {
        guard registration === session, !busy, !session.saving, let catalog else { return }
        let items = session.selected
        guard !items.isEmpty else { return }
        session.saving = true
        busy = true
        defer { busy = false; session.saving = false }
        do {
            let available = Set(self.items.map(\.id))
            guard items.allSatisfy({ available.contains($0.id) }) else { throw RegistrationError.outdated }
            guard let form = session.formForSave else {
                session.error = "タグの引用符と区切り文字を確認してください。"
                return
            }
            let receipt = try await catalog.registerBatch(form, items: items)
            remember(receipt, "\(receipt.count) 件に保存")
            registration = nil
            if let paused, !Set(paused.assets.map(\.id)).isDisjoint(with: items.map(\.id)) { self.paused = nil }
            busy = false
            await reload()
        } catch InfoError.source {
            session.error = "配布元・規約には認証情報のない公開ページの URL を入力してください。"
        } catch InfoError.date {
            session.error = "入手日は 2026-04-01 の形式で入力してください。"
        } catch PostingError.id {
            session.error = "ニコニコ作品IDは空白やカンマを含まない1件のIDを入力してください。"
        } catch RegistrationError.unchanged {
            session.error = "保存する変更がありません。"
        } catch RegistrationError.empty {
            session.error = "配布元、作者、タグ、メモ、投稿用情報のいずれかを入力してください。"
        } catch {
            session.error = "保存できませんでした。対象の素材と入力内容を確認してください。"
        }
    }

    func deferIntake() async {
        guard !busy, let catalog else { return }
        busy = true
        defer { busy = false }
        do {
            try await catalog.deferIntake(for: batchItems)
            busy = false
            await reload()
        } catch {
            errorMessage = "通知を閉じられませんでした。"
        }
    }

    func dismissIntakeNotice() { intakeNotice = nil }

    func chooseRoot(_ root: FolderRoot) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = root == .materials
        panel.prompt = root == .materials ? "追加" : "選択"
        panel.title = root.title + "のフォルダを選択"
        guard panel.runModal() == .OK, let url = panel.urls.first else { return }
        do {
            if root == .materials { try draft.addMaterials(panel.urls) }
            else { try draft.chooseRoot(url, for: root) }
            setupError = nil
        } catch FolderError.duplicateDirectory {
            setupError = "登録済みのフォルダが含まれています。追加する場所だけを選んでください。"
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
            paused = nil
            undoStack.removeAll()
            repeated = TagEdit()
            editMessage = nil
            editMessageIsFilenameTag = false
            folders = draft
            observe()
            revision += 1
            results = [:]
            errorMessage = nil
            setupError = nil
            for library in Library.allCases where folders.configured(library) {
                results[library] = try await catalog.scan(library, analyzeFootage: self.library == .footage)
            }
        } catch let error as FilenameTagError {
            setupError = error.localizedDescription
        } catch {
            setupError = "登録または読み込みに失敗しました。保存先とフォルダの状態を確認してください。"
        }
    }
}
