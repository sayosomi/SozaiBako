import SozaiCore
import SwiftUI

extension MediaType {
    var icon: String {
        switch self {
        case .image: "photo"
        case .audio: "waveform"
        case .video: "film"
        case .timeline: "timeline.selection"
        case .project: "doc.badge.gearshape"
        case .other: "doc"
        }
    }

    func tint(_ colors: Palette) -> Color {
        switch self {
        case .image: colors.accent
        case .audio: colors.blue
        case .video: colors.purple
        default: colors.secondary
        }
    }
}

@MainActor
private final class SearchInput: ObservableObject {
    @Published var dropTarget = false
    @Published var focused = false
    @Published var cursor = 0
    @Published var transferBreakdown: Bool? = nil
    @Published var relatedFocus: UUID?
}

struct LibraryView: View {
    @ObservedObject var keys: KeyController
    @StateObject private var input = SearchInput()
    @StateObject private var panel = PanelController()
    @StateObject private var sidebarSettings = SidebarSettings()
    @StateObject private var model = LibraryModel()
    @Environment(\.colorScheme) private var system
    @Environment(\.openURL) private var openURL
    @AppStorage("takeLayout") private var takeLayout: TakeLayout = .grid
    @AppStorage("appearance") private var appearance: Appearance = .automatic
    @AppStorage("sidebarWidth") private var sidebarWidth = 184.0
    @AppStorage("detailWidth") private var detailWidth = 246.0
    private var colors: Palette { Palette(scheme: appearance.scheme ?? system) }

    var body: some View {
        VStack(spacing: 0) {
            if panel.compact { compactHeader } else { header }
            rule
            GeometryReader { space in
                panes(width: space.size.width)
            }
            if panel.compact && sidebarSettings.searching && model.showsFilenameTagFeedback {
                editFeedback.padding(.horizontal, 12).padding(.vertical, 6)
            }
            rule
            footer
        }
        .buttonStyle(.plain)
        .foregroundStyle(colors.text)
        .background(colors.base)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: PanelGeometry.minimum(compact: panel.compact).width,
               minHeight: PanelGeometry.minimum(compact: panel.compact).height)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self) { urls, _ in
            guard !model.busy, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
            model.receive(urls)
            return true
        } isTargeted: { input.dropTarget = $0 }
        .overlay {
            if input.dropTarget && !model.busy {
                Label("素材フォルダに追加", systemImage: "plus.circle.fill")
                    .padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    .allowsHitTesting(false)
            }
        }
        .background(WindowReader(panel: panel, keys: keys))
        .onChange(of: disabledDetails, initial: true) { _, value in keys.disabledDetails = value }
        .onReceive(keys.actions) { perform($0) }
        .sheet(isPresented: $keys.editing) {
            ShortcutEditor(keys: keys)
        }
        .onChange(of: keys.editing) { _, editing in
            if editing { model.preview.stop() }
        }
        .preferredColorScheme(appearance.scheme)
        .task { await model.open() }
        .task(id: durationRequest) {
            if durationRequest != nil { await model.readDurations() }
        }
        .task(id: fileRequest) {
            if let fileRequest { await model.readSearchFiles(dimensions: fileRequest.dimensions) }
        }
        .onChange(of: panel.compact && sidebarSettings.searching) { _, covered in
            if covered { model.preview.stop() }
        }
        .onChange(of: model.setup) { _, open in if open { model.preview.stop() } }
        .onDisappear {
            model.preview.stop()
            model.stopObserving()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willHideNotification)) { _ in
            model.preview.stop()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willMiniaturizeNotification)) { _ in
            model.preview.stop()
        }
        .sheet(isPresented: $sidebarSettings.editing) {
            SidebarEditor(settings: sidebarSettings)
        }
        .sheet(isPresented: Binding(get: { model.historyWork != nil }, set: { if !$0 { model.historyWork = nil } })) {
            HistoryEditor(model: model, colors: colors)
        }
        .sheet(item: $model.applicationOpenSession) { session in
            ApplicationOpenPicker(model: model, session: session)
        }
        .sheet(item: $model.trashSession) { session in
            TrashConfirmation(model: model, session: session)
        }
        .sheet(item: $model.restoreTrashSession) { session in
            RestoreTrashConfirmation(model: model, session: session)
        }
        .sheet(item: $model.versionSession) { session in
            VersionEditor(model: model, session: session)
        }
        .sheet(item: $model.workSession) { session in
            WorkEditor(model: model, session: session)
        }
        .sheet(item: $model.productionSession) { session in
            ProductionEditor(session: session, model: model).buttonStyle(.automatic)
        }
        .sheet(item: $model.materialGroupSession) { session in
            MaterialGroupEditor(model: model, session: session)
        }
        .sheet(item: $model.groupSession) { session in
            GroupEditor(session: session, model: model)
        }
        .sheet(item: $model.appearances) { session in
            AppearancePicker(session: session, model: model, colors: colors, open: openAppearance)
        }
        .sheet(item: Binding(get: { model.registration }, set: { if $0 == nil { model.postponeRegistration() } })) {
            RegistrationEditor(session: $0, model: model, keys: keys, compact: panel.compact)
        }
        .sheet(item: $model.tags) { TagEditor(session: $0, model: model) }
        .sheet(item: $model.info) { session in
            InfoEditor(session: session, model: model)
        }
        .sheet(item: $model.enlarged) { item in
            ImageOverlay(item: item, colors: colors) { model.enlarged = nil }
                .onAppear { keys.showingImage = true }
                .onDisappear { keys.showingImage = false }
        }
        .sheet(isPresented: $model.autoTagsOpen) {
            FilenameTagEditor(model: model).buttonStyle(.automatic)
        }
        .sheet(isPresented: $model.setup) {
            FolderSetup(model: model).buttonStyle(.automatic)
        }
    }

    private var countedQueries: [LibraryQuery] {
        guard !panel.compact, sidebarSettings.entries(in: model.library).contains(.searches) else { return [] }
        return sidebarSettings.entries(.searches, in: model.library).compactMap {
            guard case .saved(let id) = $0 else { return nil }
            return sidebarSettings.book.entry(id)?.query
        }
    }

    private var durationRequest: Int? {
        guard model.library != .footage else { return nil }
        return model.query.needsDuration || countedQueries.contains(where: \.hasLengthFilter) ? model.durationRevision : nil
    }

    private struct FileRequest: Equatable {
        let revision: Int
        let dimensions: Bool
    }

    private var fileRequest: FileRequest? {
        guard model.library != .footage else { return nil }
        let queries = [model.query] + countedQueries
        let dimensions = queries.contains(where: \.needsDimensions)
        guard dimensions || queries.contains(where: \.needsBytes) else { return nil }
        return FileRequest(revision: model.durationRevision, dimensions: dimensions)
    }

    private func toggleSearch() {
        input.focused = false
        panel.details = false
        sidebarSettings.searching.toggle()
    }

    private func toggleDetails() {
        if sidebarSettings.searching {
            sidebarSettings.searching = false
            if !panel.compact { model.showsDetails = true; return }
        }
        if panel.compact { panel.details.toggle() } else { model.showsDetails.toggle() }
    }

    private var disabledDetails: Set<KeyAction> {
        let covered = panel.compact && sidebarSettings.searching
        return Set(KeyAction.materialActions.filter {
            (covered && !($0 == .undoEdit && model.canUndoFilenameTags)) || model.busy || ($0 == .repeatTags && model.repeated.adding.isEmpty) ||
            ($0 == .undoEdit && !model.canUndoEdit) || $0.materialDetail(in: model.library, count: model.chosen.count) == nil
        })
    }

    private func perform(_ action: KeyAction) {
        guard model.registration == nil, model.appearances == nil, model.historyWork == nil,
              model.info == nil, model.tags == nil, model.materialGroupSession == nil, model.groupSession == nil, model.workSession == nil, model.versionSession == nil, model.applicationOpenSession == nil, model.trashSession == nil, model.restoreTrashSession == nil,
              model.productionSession == nil, !model.setup, !model.autoTagsOpen, !keys.editing, !sidebarSettings.editing else { return }
        if model.enlarged != nil {
            if action == .back { model.enlarged = nil }
            return
        }
        if panel.compact && sidebarSettings.searching {
            switch action {
            case .search, .call, .conditions, .details, .back, .mode: break
            case .undoEdit where model.canUndoFilenameTags: break
            default: return
            }
        }
        if let detail = action.materialDetail(in: model.library, count: model.chosen.count) {
            guard !disabledDetails.contains(action) else { return }
            panel.details = false
            switch detail {
            case .repeatTags: Task { await model.saveTags() }
            case .undoEdit: Task { await model.undoEdit() }
            case .edit(let field): model.editInfo(focus: field)
            case .license: model.editInfo(focusPosting: true)
            case .works:
                model.preview.stop()
                if let item = model.selected { model.appearances = AppearanceSession(item) }
            }
            return
        }
        switch action {
        case .call: panel.call()
        case .openWork:
            if model.library == .works { panel.details = false; model.openHistory(model.selected) }
            if model.library == .materials, model.paused != nil || !model.batchItems.isEmpty {
                panel.details = false
                model.beginRegistration(resume: model.paused != nil)
            }
        case .conditions: toggleSearch()
        case .search:
            if panel.compact { sidebarSettings.searching = false }
            input.focused = true
        case .details: toggleDetails()
        case .mode: panel.switchMode()
        case .reject: Task { await model.toggleRejected() }
        case .favorite:
            if model.canToggleFavorite { Task { await model.toggleFavorite() } }
        case .preview:
            if model.selectedRow.map({ MediaType($0.file) }) == .image { model.enlargeSelection() }
            else { model.togglePlayback() }
        case .back:
            if input.focused { input.focused = false }
            else if sidebarSettings.searching { sidebarSettings.searching = false }
            else if panel.details { panel.details = false }
            else if model.preview.file != nil { model.preview.stop() }
            else if model.canGoBack { Task { await model.goBack() } }
            else if panel.compact { panel.hide() }
            else { model.showsDetails = false }
        default:
            let width = panel.scroller?.contentView.bounds.width ?? 0
            let takes = model.library == .footage && takeLayout == .grid
            let cell: CGFloat = (takes || model.library == .works) ? takeWidth : (panel.compact ? 92 : 140)
            let columns = model.query.type == .image || takes || model.library == .works ? max(1, Int((width + 12) / (cell + 12))) : 1
            model.move(action, columns: columns)
        }
    }

    private var scrollReference: some View {
        ScrollReference(panel: panel).allowsHitTesting(false)
    }

    private var rule: some View { colors.border.frame(height: 1) }

    private func panes(width: CGFloat) -> some View {
        let search = sidebarSettings.searching
        let layout = PaneWidths(total: width, left: sidebarWidth, right: detailWidth,
                                rightVisible: search || model.showsDetails, searching: search)
        return HStack(spacing: 0) {
            if !panel.compact {
                sidebar.frame(width: layout.left).background(colors.surface)
                PaneDivider(label: "左ペイン", width: layout.left, range: layout.leftRange,
                            direction: 1, reset: 184, stored: $sidebarWidth, colors: colors)
            }
            if !panel.compact || !search { collection }
            if !panel.compact && (search || model.showsDetails) {
                PaneDivider(label: "右ペイン", width: layout.right, range: layout.rightRange,
                            direction: -1, reset: 246, stored: $detailWidth, colors: colors)
            }
            if search {
                SearchEditor(settings: sidebarSettings, model: model, colors: colors, compact: panel.compact)
                    .id(model.library)
                    .frame(width: panel.compact ? nil : layout.right)
                    .background(colors.surface)
            } else if !panel.compact && model.showsDetails {
                details.frame(width: layout.right).background(colors.surface)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Label("SozaiBako", systemImage: "square.3.layers.3d")
                .font(.headline).foregroundStyle(colors.text).frame(width: 92)
            Spacer(minLength: 0)
            HStack(spacing: 3) {
                ForEach(Library.allCases, id: \.self) { library in
                    let active = library == model.library
                    Button {
                        Task { await model.switchTo(library) }
                    } label: {
                        Label(library.title, systemImage: library.icon)
                            .font(.system(size: 13, weight: active ? .bold : .medium))
                            .foregroundStyle(active ? colors.text : colors.secondary)
                            .frame(width: 106, height: 30)
                            .background(active ? colors.surface : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(active ? .isSelected : [])
                    .disabled(model.busy)
                }
            }
            .padding(3).background(colors.raised, in: RoundedRectangle(cornerRadius: 10))
            Spacer(minLength: 0)
            if model.library == .materials {
                Button { model.openIntake() } label: {
                    Image(systemName: "plus").frame(width: 28, height: 30)
                }
                .accessibilityLabel("素材を追加").help("ファイル・フォルダを追加")
                .disabled(model.busy)
            }
            if model.library == .works {
                Button { model.editWork() } label: {
                    Label("作品を追加", systemImage: "plus").padding(.horizontal, 8)
                }.disabled(model.busy)
            }
            Button { Task { await model.reload() } } label: {
                Image(systemName: "arrow.clockwise").frame(width: 30, height: 30)
            }
            .accessibilityLabel("再読み込み").help("再読み込み").disabled(model.busy)
            Button { toggleDetails() } label: {
                Image(systemName: "sidebar.right")
                    .foregroundStyle(model.showsDetails && !sidebarSettings.searching ? colors.accent : colors.secondary)
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel(model.showsDetails && !sidebarSettings.searching ? "詳細を閉じる" : "詳細を表示")
            .help(keys.help("詳細の表示を切り替える", .details))
            modeButton
        }
        .padding(.leading, 80).padding(.trailing, 18)
        .frame(height: 58).background(colors.surface)
    }

    private var modeButton: some View {
        Button { panel.switchMode() } label: {
            Image(systemName: panel.compact ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                .frame(width: 28, height: 30)
        }
        .accessibilityLabel(panel.compact ? "通常表示" : "コンパクト表示")
        .help(keys.help("表示を切り替える", .mode))
    }

    private var compactHeader: some View {
        HStack(spacing: 5) {
            Menu {
                ForEach(Library.allCases, id: \.self) { group in
                    Button(group.title) { Task { await model.switchTo(group) } }
                }
                Divider()
                if model.library == .materials { Button("素材を追加") { model.openIntake() } }
                if model.library == .works { Button("作品を追加") { model.editWork() } }
                Button("再読み込み") { Task { await model.reload() } }
                Button("フォルダ設定") { model.setup = true }
                Button("自動タグ付け") { model.openFilenameTags() }
                Button("キー設定") { keys.editing = true }
            } label: {
                Label(model.library.title, systemImage: model.library.icon).fixedSize()
            }
            .menuStyle(.borderlessButton).fixedSize().disabled(model.busy)
            Spacer(minLength: 0)
            Button { panel.pinned.toggle() } label: {
                Image(systemName: panel.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(panel.pinned ? colors.accent : colors.secondary)
                    .frame(width: 28, height: 30)
            }
            .accessibilityLabel(panel.pinned ? "固定を解除" : "最前面に固定")
            .help("最前面の切り替え")
            Button { toggleDetails() } label: {
                Image(systemName: "info.circle").frame(width: 28, height: 30)
            }
            .accessibilityLabel("詳細を表示").help(keys.help("詳細を表示", .details))
            .popover(isPresented: $panel.details) {
                details.frame(width: 250, height: 380).background(colors.surface)
                    .background(DetailReference(keys: keys))
                    .foregroundStyle(colors.text).buttonStyle(.plain)
            }
            modeButton
        }
        .padding(.leading, 84).padding(.trailing, 12)
        .frame(height: 46).background(colors.surface)
    }

    private var compactKinds: some View {
        HStack(spacing: 4) {
            ForEach([nil, .image, .audio, .video, .timeline, .project] as [MediaType?], id: \.self) { type in
                let active = type == model.query.type
                Button {
                    input.focused = false
                    model.query.type = type
                } label: {
                    Text(type == .timeline ? "DRT" : type?.name ?? "すべて")
                        .font(.system(size: 12, weight: active ? .bold : .medium))
                        .foregroundStyle(active ? colors.accent : colors.secondary)
                        .frame(maxWidth: .infinity).frame(height: 26)
                        .background(active ? colors.accent.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(3).background(colors.surface, in: RoundedRectangle(cornerRadius: 8))
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(sidebarSettings.entries(in: model.library), id: \.self) { group in
                        let rows = sidebarSettings.entries(group, in: model.library)
                        if !rows.isEmpty {
                            Text(group.label(in: model.library, book: sidebarSettings.book)).font(.caption.bold()).foregroundStyle(colors.secondary)
                                .padding(.leading, 10).padding(.top, 10).padding(.bottom, 4)
                            ForEach(rows, id: \.self) { item in sideButton(item) }
                        }
                    }
                    if model.library == .materials, !model.folders.materialPaths.isEmpty {
                        Text("登録フォルダ").font(.caption.bold()).foregroundStyle(colors.secondary)
                            .padding(.leading, 10).padding(.top, 10).padding(.bottom, 4)
                        ForEach(model.folders.materialPaths, id: \.self) { path in
                            let active = model.query.materialFolder == path
                            let state = model.results[.materials]?.materialStates[path]
                            let label = model.folders.displayName(for: path)
                            sidebarButton(label, state == .ready ? "folder" : "folder.badge.questionmark",
                                          active, model.materialCounts[path, default: 0]) {
                                model.query.materialFolder = active ? nil : path
                            }.help(path)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Button { sidebarSettings.editing = true } label: {
                Label("左パネルの設定", systemImage: "slider.horizontal.3")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                    .frame(height: 26).contentShape(Rectangle())
            }
            Button { keys.editing = true } label: {
                Label("キー設定", systemImage: "keyboard")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                    .frame(height: 26).contentShape(Rectangle())
            }
            Button { model.openFilenameTags() } label: {
                Label("自動タグ付け", systemImage: "tag")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10)
                    .frame(height: 26).contentShape(Rectangle())
            }.disabled(model.busy || model.catalog == nil)
            Button { model.setup = true } label: {
                Label("フォルダ設定", systemImage: "folder.badge.gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .contentShape(Rectangle())
            }
            .disabled(model.busy)
        }
        .padding(.horizontal, 11).padding(.top, 22).padding(.bottom, 10)
    }

    @ViewBuilder
    private func sideButton(_ item: SideItem) -> some View {
        let total = model.sidebarCount(item, book: sidebarSettings.book)
        switch item {
        case .saved(let id):
            if let saved = sidebarSettings.book.entry(id) {
                sideRow(item, "bookmark", model.query == saved.query, total) {
                    sidebarSettings.searching = false
                    model.query = saved.query
                }.help(saved.name)
            }
        case .companion(let filter):
            sideRow(item, filter.icon, model.query.companionFilters.contains(filter), total) {
                model.query.toggleCompanionFilter(filter)
            }.disabled(model.query.problem != nil)
        case .inbox(let filter):
            sideRow(item, "tray.and.arrow.down", model.query.inbox == filter, total) {
                model.query.inbox = model.query.inbox == filter ? nil : filter
            }.help(InboxFilter.hint)
        case .usage(let filter):
            sideRow(item, "clock", model.query.usage == filter, total) {
                model.query.usage = model.query.usage == filter ? nil : filter
            }
        case .work(let filter):
            sideRow(item, filter == .noProject ? "archivebox" : "tray", model.query.workFilter == filter,
                    total) {
                model.query.workFilter = model.query.workFilter == filter ? nil : filter
            }
        case .mark(let mark):
            sideRow(item, mark == .rejected ? "xmark.circle" : "circle",
                    model.query.takeMark == mark, total) {
                model.query.takeMark = model.query.takeMark == mark ? nil : mark
            }
        case .favorites:
            sideRow(item, "star", model.query.favoritesOnly, total) {
                model.query.favoritesOnly.toggle()
            }
        case .missing:
            sideRow(item, "link", model.query.missingSource, total) {
                model.query.missingSource.toggle()
            }
        case .all:
            sideRow(item, model.library.icon, model.query == LibraryQuery(), total) {
                model.query = LibraryQuery()
            }
        case .kind(let type):
            sideRow(item, type.icon, model.query.type == type, total) {
                model.query.type = model.query.type == type ? nil : type
            }
        default: EmptyView()
        }
    }

    private func sideRow(_ item: SideItem, _ icon: String, _ active: Bool, _ total: Int,
                         action: @escaping () -> Void) -> some View {
        sidebarButton(item.label(in: model.library, book: sidebarSettings.book), icon, active, total, action: action)
    }

    private func sidebarButton(_ title: String, _ icon: String, _ active: Bool, _ total: Int,
                               action: @escaping () -> Void) -> some View {
        Button {
            action()
            input.focused = false
        } label: {
            HStack {
                Image(systemName: icon).frame(width: 17)
                Text(title).fontWeight(active ? .semibold : .regular).lineLimit(1)
                Spacer(minLength: 1)
                Text("\(total)").font(.caption).monospacedDigit()
            }
            .padding(.horizontal, 9).frame(height: 31)
            .foregroundStyle(active ? colors.accent : colors.text)
            .background(active ? colors.accent.opacity(0.17) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func select(_ item: Asset, flags: NSEvent.ModifierFlags = []) {
        input.focused = false
        model.selection.select(item.id, in: model.visible, extend: flags.contains(.shift),
                               toggle: flags.contains(.command))
    }

    private func activate(_ item: Asset, flags: NSEvent.ModifierFlags? = nil) {
        input.focused = false
        // チェックボタンを直接押しても行のマウス操作と同じ修飾キーを扱う。
        let event = NSApp.currentEvent
        let modifiers = flags ?? (event?.type == .leftMouseUp ? event?.modifierFlags : nil) ?? []
        model.activateRow(item.id, compact: panel.compact, extend: modifiers.contains(.shift),
                          toggle: modifiers.contains(.command))
    }

    private func bodyFileMenu(_ row: Int64? = nil) -> FileMenuPresentation? {
        guard !model.busy, model.applicationOpenSession == nil, model.trashSession == nil, model.restoreTrashSession == nil,
              let request = BodyFileContext(library: model.library, row: row, selection: model.selection,
                                            visible: model.visible, activeVersions: model.activeVersions, projection: model.materialProjection) else { return nil }
        let opening = model.fileOpeningPlan(request.files, library: request.library)
        return FileMenuPresentation(title: request.title, actions: request.actions) { action in
            guard let targets = model.fileContextTargets(request),
                  model.adoptFileContextTargets(request, action: action) else {
                model.reportFileActionError("表示中の原本または選択中の版が変わりました。改めて確認してください。")
                return
            }
            input.focused = false
            input.transferBreakdown = nil
            switch action {
            case .finder, .openDefault, .openWith:
                model.runFileAction(action, plan: opening, materialGroupClaims: request.materialGroupClaims, validate: { model.fileContextTargets(request) != nil })
            case .details:
                showFileDetails(related: false)
            case .editCompanions:
                guard targets.count == 1, let item = targets.first else { return }
                if item.library == .works, let version = model.version(for: item), item.work != nil {
                    panel.details = false
                    model.preview.stop()
                    model.versionSession = VersionSession(item, version: version, items: model.items)
                } else { showFileDetails(related: true) }
            case .editInfo:
                panel.details = false
                if model.library == .works {
                    guard targets.count == 1, let item = targets.first else { return }
                    model.editWork(item)
                } else { model.editInfo() }
            case .editTags:
                panel.details = false
                model.editInfo(focus: .tags)
            case .createGroup, .addToGroup, .manageGroup, .removeFromGroup, .dissolveGroup:
                panel.details = false
                model.beginMaterialGroup(action, request: request)
            case .copySpeech:
                guard targets.count == 1, let item = targets.first else { return }
                Task { await model.copySpeech(item) }
            case .trash:
                panel.details = false
                guard opening.unavailable.isEmpty else {
                    model.reportFileActionError("原本が未接続・欠落、または変更されています。再読み込みして確認してください。")
                    return
                }
                // 右クリック元の対象を固定した選択にして、既存の確認・共通移動処理だけを使う。
                Task {
                    guard model.fileContextTargets(request) != nil,
                          model.chosen.map(\.id) == request.entries.map(\.asset),
                          opening.unavailable.isEmpty else {
                        model.reportFileActionError("表示中の選択または原本が変わりました。改めて確認してください。")
                        return
                    }
                    await model.prepareSelectedTrash()
                }
            }
        }
    }

    private func showFileDetails(related: Bool) {
        sidebarSettings.searching = false
        input.relatedFocus = related ? UUID() : nil
        if panel.compact { panel.details = true } else { model.showsDetails = true }
    }

    @ViewBuilder
    private func bodyMenuRows(_ item: Asset) -> some View {
        if let menu = bodyFileMenu(item.id) { FileMenuRows(presentation: menu) }
    }

    private func transferPlan(_ item: Asset? = nil) -> TransferPlan {
        TransferPlan(targets: model.operationTargets(item, dragging: true), original: model.original)
    }

    private func clearDragFailure() {
        model.dragFailed = false
        model.dragFailureReason = nil
    }

    private func drag(_ item: Asset? = nil) -> DragSource {
        let shown = transferPlan(item)
        return DragSource(identity: .init(library: model.library, asset: item?.id,
                                   original: item.map(model.original), compact: panel.compact, multiple: model.selection.multiple, transfer: shown), files: {
            clearDragFailure()
            let targets = model.operationTargets(item, dragging: true)
            guard shown == transferPlan(item), !targets.contains(where: { model.originalUnavailable($0) || ($0.library == .footage && !model.canReadOriginal($0)) }) else {
                model.dragFailureReason = "代表または選択した原本を確認できません。再読み込みしてください。"
                return []
            }
            return shown.bodies
        }, failure: { model.dragFailed = true }, click: { flags in
            if let item { activate(item, flags: flags) }
        }, contextMenu: item.map { row in { bodyFileMenu(row.id) } })
    }

    private func transferHandle(_ inclusive: Bool, plan: TransferPlan) -> some View {
        let enabled = inclusive ? plan.canInclude && !model.busy : !plan.bodies.isEmpty
        let title = inclusive ? (plan.issues.isEmpty ? "付属込み \(plan.files.count)" : "要確認") : "本体 \(plan.bodies.count)"
        let showing = Binding(get: { input.transferBreakdown == inclusive }, set: { if !$0 { input.transferBreakdown = nil } })
        return Button {
            input.transferBreakdown = inclusive
        } label: {
            Label(title, systemImage: inclusive ? "doc.on.doc" : "square.and.arrow.up")
                .fontWeight(.semibold).foregroundStyle(enabled ? colors.base : colors.secondary)
                .padding(.horizontal, 8).frame(height: 28)
                .background(enabled ? colors.purple : colors.raised, in: RoundedRectangle(cornerRadius: 8))
        }
        .disabled(!enabled && (!inclusive || plan.issues.isEmpty))
        .overlay {
            if enabled {
                DragSource(identity: .init(library: model.library, asset: nil, original: nil,
                                           compact: panel.compact, multiple: model.selection.multiple, transfer: plan), files: {
                    clearDragFailure()
                    let targets = model.operationTargets(dragging: true)
                    guard !targets.contains(where: { model.originalUnavailable($0) || ($0.library == .footage && !model.canReadOriginal($0)) }) else {
                        model.dragFailureReason = "代表または選択した原本が不在です。"; return []
                    }
                    if !inclusive {
                        guard transferPlan() == plan else { return [] }
                        return plan.bodies
                    }
                    guard !model.busy else {
                        model.dragFailureReason = "関連を確認中です。完了後にもう一度ドラッグしてください。"
                        return []
                    }
                    let problems = plan.validationIssues(targets: targets, context: model.results[model.library]?.transferContext,
                                                       folders: model.folders, workContext: model.results[model.library]?.workTransferContext, original: model.original)
                    if !problems.isEmpty {
                        model.dragFailureReason = problems.joined(separator: "／") + " 再読み込みして確認してください。"
                        return []
                    }
                    return plan.files
                }, failure: { model.dragFailed = true }, click: { _ in input.transferBreakdown = inclusive })
            }
        }
        .help(inclusive && !plan.issues.isEmpty ? plan.issues.joined(separator: "\n") : title + "：ドラッグで渡す／クリックで内訳")
        .popover(isPresented: showing) {
            let current = transferPlan()
            VStack(alignment: .leading, spacing: 6) {
                Text(inclusive ? "付属込みの内訳" : "本体の内訳").font(.headline)
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(inclusive ? current.files : current.bodies, id: \.path) { file in
                            Label(file.lastPathComponent, systemImage: "doc").textSelection(.enabled)
                        }
                        if inclusive {
                            ForEach(current.issues, id: \.self) { issue in
                                Label(issue, systemImage: "exclamationmark.triangle")
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 220)
                if inclusive && !current.issues.isEmpty { Text("関連を確認するまで一式は渡せません。").font(.caption) }
            }.padding(12).frame(width: 280)
        }
    }

    private var searchBar: some View {
        let options = input.focused ? model.completions() : []
        return VStack(alignment: .leading, spacing: 7) {
            searchControls(options)
            if !options.isEmpty {
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            Text("↑↓  Tab").foregroundStyle(colors.secondary)
                            ForEach(options.indices, id: \.self) { index in
                                Button(options[index].label) { apply(options[index]) }
                                    .padding(.horizontal, 7).frame(height: 24)
                                    .background(index == input.cursor ? colors.blue.opacity(0.18) : colors.surface,
                                                in: RoundedRectangle(cornerRadius: 5))
                                    .id(index)
                            }
                        }.font(.callout)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .onChange(of: input.cursor) { _, index in reader.scrollTo(index) }
                }
            }
            if let path = model.query.materialFolder {
                let removed = !model.folders.materialPaths.contains(path)
                Button { model.query.materialFolder = nil } label: {
                    HStack {
                        Label(model.folders.displayName(for: path) + (removed ? "（登録解除済み）" : ""), systemImage: "folder")
                        Image(systemName: "xmark.circle.fill")
                    }.lineLimit(1).foregroundStyle(colors.blue)
                }.help(path + " の絞り込みを解除")
            }
            SearchChips(query: $model.query, colors: colors)
        }
        .onChange(of: model.query.expression) { input.cursor = 0 }
    }

    private func apply(_ option: SearchCompletion) {
        model.query.expression = option.expression
        input.focused = true
    }

    private func searchControls(_ options: [SearchCompletion]) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                Button { input.focused = true } label: {
                    Image(systemName: "magnifyingglass").foregroundStyle(colors.secondary)
                }
                .accessibilityLabel("検索").help(keys.help("検索", .search))
                SearchField(text: $model.query.expression, focused: $input.focused) { step in
                    guard !options.isEmpty else { return false }
                    let index = (input.cursor + step + options.count) % options.count
                    if step == 0 { apply(options[index]) } else { input.cursor = index }
                    return true
                }
                if !model.query.expression.isEmpty {
                    Button { model.query.expression = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(colors.secondary)
                    }
                    .accessibilityLabel("検索式を消す")
                }
            }
            .padding(.horizontal, 10).frame(height: 31)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(input.focused ? colors.accent : colors.border))
            Button { toggleSearch() } label: {
                Image(systemName: "line.3.horizontal.decrease.circle").font(.title3)
                    .foregroundStyle(sidebarSettings.searching ? colors.accent : colors.blue).frame(width: 27, height: 31).contentShape(Rectangle())
            }
            .accessibilityLabel("検索条件").help(keys.help("検索条件と保存", .conditions))
            Menu {
                Picker("並べ替え", selection: $model.query.sort) {
                    Text("標準順").tag(nil as LibrarySort?)
                    ForEach(LibrarySort.options(in: model.library), id: \.self) { sort in
                        Text(sort.rawValue).tag(Optional(sort))
                    }
                }.pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .foregroundStyle(model.query.sort == nil ? colors.secondary : colors.blue)
                    .frame(width: 24, height: 30)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("並べ替え").help(model.query.sort?.rawValue ?? "並べ替え")
            Button {
                input.focused = false
                model.query.favoritesOnly.toggle()
            } label: {
                Label("お気に入り", systemImage: model.query.favoritesOnly ? "star.fill" : "star")
                    .foregroundStyle(model.query.favoritesOnly ? colors.accent : colors.secondary)
                    .padding(.horizontal, 8).frame(height: 31).fixedSize()
                    .background(model.query.favoritesOnly ? colors.accent.opacity(0.14) : colors.surface,
                                in: RoundedRectangle(cornerRadius: 8))
            }
            .accessibilityAddTraits(model.query.favoritesOnly ? .isSelected : [])
            .help("お気に入りだけを表示")
        }
    }

    private var takeWidth: CGFloat { panel.compact ? 140 : 170 }

    private var takeCollection: some View {
        let selected = Set(model.chosen.map(\.id))
        let column = takeLayout == .grid ? GridItem(.adaptive(minimum: takeWidth), spacing: 12) : GridItem(.flexible())
        return LazyVGrid(columns: [column], spacing: 10) {
            if model.query.sort != nil {
                ForEach(model.visible) { item in
                    takeCell(item, selected: selected)
                }
            } else {
                ForEach(model.groups) { section in
                    Section {
                        ForEach(section.items) { item in
                            takeCell(item, selected: selected)
                        }
                    } header: {
                        TakeHeader(section: section, model: model, colors: colors)
                    }
                }
            }
        }
        .scrollTargetLayout().background(scrollReference).padding(.bottom, 14)
    }

    @ViewBuilder
    private func takeCell(_ item: Asset, selected: Set<Int64>) -> some View {
        if MediaType(item.file) == .image {
            if takeLayout == .grid { tile(item, active: selected.contains(item.id)) }
            else { row(item, active: selected.contains(item.id)) }
        } else {
            TakeTile(item: item, style: takeLayout, active: selected.contains(item.id),
                     multiple: model.selection.multiple, available: !model.originalUnavailable(item), colors: colors,
                     preview: model.preview, revision: model.revision, drag: drag(item),
                     activate: { activate(item) }, select: { select(item) }, togglePlayback: {
                         if model.selectedRow?.id == item.id { model.togglePlayback() }
                     })
                .contextMenu { bodyMenuRows(item) }
        }
    }

    @ViewBuilder
    private func materialCell(_ item: Asset, active: Bool, grid: Bool) -> some View {
        let projection = model.materialProjection
        let membership = projection?.memberships[item.id]
        VStack(alignment: .leading, spacing: 5) {
            if let group = projection?.headers[item.id] {
                HStack(spacing: 4) {
                    Button { model.toggleMaterialGroup(group) } label: {
                        Image(systemName: projection?.expanded.contains(group.record.id) == true ? "chevron.down" : "chevron.right")
                    }.buttonStyle(.plain).disabled(group.active.count < 2 || model.busy)
                        .accessibilityLabel(projection?.expanded.contains(group.record.id) == true ? "グループを折りたたむ" : "グループを展開")
                    Text(group.title).font(.caption.bold()).lineLimit(1)
                    Spacer(minLength: 0)
                    Button { model.openMaterialGroup(group) } label: { Image(systemName: "ellipsis.circle") }
                        .buttonStyle(.plain).disabled(model.busy).accessibilityLabel("素材グループを編集")
                }
                HStack(spacing: 4) {
                    Text("\(projection?.matchedMembers(group) ?? 0)/\(group.active.count)件一致")
                    if group.record.members.count != group.active.count {
                        Text("復元待ち等 \(group.record.members.count - group.active.count)")
                    }
                }.font(.caption2).foregroundStyle(colors.secondary).lineLimit(2)
                if let representative = group.representative {
                    Text("代表: " + representative.file.lastPathComponent + (group.unavailable.contains(representative.id) ? " · 原本不在" : ""))
                        .font(.caption2).lineLimit(1).help(representative.file.path)
                }
                if let batch = projection?.collapsed[item.id] {
                    Text("ドラッグ1件・一括操作 \(batch.count)件").font(.caption2).foregroundStyle(colors.blue)
                }
            }
            if let membership, projection?.collapsed[item.id] == nil {
                HStack {
                    Text(membership.title).foregroundStyle(colors.secondary).lineLimit(1)
                    if membership.representative?.id == item.id { Text("代表").foregroundStyle(colors.blue) }
                    if projection?.matching.contains(item.id) != true { Text("非一致").foregroundStyle(colors.secondary) }
                    if membership.unavailable.contains(item.id) { Text("原本不在").foregroundStyle(colors.warning) }
                }.font(.caption2)
            }
            if projection?.isUnavailable(item) == true {
                Button { select(item) } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(item.rowTitle, systemImage: "exclamationmark.triangle").lineLimit(2)
                        Text("原本不在・未接続").font(.caption).foregroundStyle(colors.warning)
                        if model.selection.multiple { SelectionCheck(active: active, colors: colors) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8).background(colors.surface, in: RoundedRectangle(cornerRadius: 8))
                }.overlay { drag(item) }
                    .contextMenu { bodyMenuRows(item) }
            } else if grid { tile(item, active: active) }
            else if MediaType(item.file) == .audio {
                SoundRow(item: item, active: active, multiple: model.selection.multiple, colors: colors,
                         preview: model.preview, revision: model.revision, drag: drag(item),
                         activate: { activate(item) }, select: { select(item) })
                    .contextMenu { bodyMenuRows(item) }
            } else if MediaType(item.file) == .video {
                VideoRow(item: item, active: active, multiple: model.selection.multiple, colors: colors,
                         preview: model.preview, revision: model.revision, drag: drag(item),
                         compact: panel.compact, activate: { activate(item) }, select: { select(item) })
                    .contextMenu { bodyMenuRows(item) }
            } else { row(item, active: active) }
        }
        .padding(membership == nil ? 0 : 4)
        .background(membership == nil ? Color.clear : colors.raised.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
        .id(item.id)
    }

    private var collection: some View {
        let items = model.visible
        let selected = model.selectedRow?.id
        let chosenIDs = Set(model.chosenRows.map(\.id))
        let groupImages = model.quickGroupImages
        return VStack(alignment: .leading, spacing: panel.compact ? 9 : 14) {
            searchBar.padding(.top, 12)
            if panel.compact && model.library == .materials { compactKinds }
            if model.library == .footage {
                HStack(spacing: 4) {
                    ForEach([nil, .video, .image] as [MediaType?], id: \.self) { kind in
                        Button { model.query.type = kind } label: {
                            Text(kind == .video ? "映像" : kind == .image ? "写真" : "すべて")
                                .font(.callout).padding(.horizontal, 9).frame(height: 26)
                                .foregroundStyle(model.query.type == kind ? colors.accent : colors.secondary)
                                .background(model.query.type == kind ? colors.accent.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                        }.accessibilityAddTraits(model.query.type == kind ? .isSelected : [])
                    }
                }.padding(3).background(colors.surface, in: RoundedRectangle(cornerRadius: 8))
                HStack(spacing: 4) {
                    ForEach(TakeLayout.allCases, id: \.self) { layout in
                        Button { takeLayout = layout } label: {
                            Label(layout == .strip && model.query.type == .image ? "リスト" : layout.rawValue,
                                  systemImage: layout == .strip && model.query.type == .image ? "list.bullet" : layout.icon)
                                .font(.callout).padding(.horizontal, 9).frame(height: 26)
                                .foregroundStyle(takeLayout == layout ? colors.accent : colors.secondary)
                                .background(takeLayout == layout ? colors.accent.opacity(0.12) : .clear,
                                            in: RoundedRectangle(cornerRadius: 5))
                        }
                        .accessibilityAddTraits(takeLayout == layout ? .isSelected : [])
                    }
                }.padding(3).background(colors.surface, in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                if !panel.compact {
                    if let type = model.query.type {
                        Button { model.query.type = nil } label: {
                            HStack(spacing: 5) {
                                Text(type.name).font(.title2.bold())
                                Image(systemName: "xmark.circle").foregroundStyle(colors.secondary)
                            }
                        }.help("種類の絞り込みを解除")
                    } else {
                        let candidates = model.library == .works && model.query.workFilter == .candidates
                        Text(candidates ? "登録候補" : model.library.title).font(.title2.bold())
                    }
                }
                Text(model.materialProjection.map { "\(items.count) 行 · 一致 \($0.matchedCount) 件" } ?? "\(items.count) 件").foregroundStyle(colors.secondary)
                Spacer(minLength: 0)
                Button { model.toggleMultipleSelection() } label: {
                    Label("複数選択", systemImage: model.selection.multiple ? "checkmark.square.fill" : "checkmark.square")
                        .font(.callout).fixedSize()
                        .foregroundStyle(model.selection.multiple ? colors.accent : colors.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                        .background(model.selection.multiple ? colors.accent.opacity(0.14) : colors.raised,
                                    in: RoundedRectangle(cornerRadius: 6))
                }
                .accessibilityAddTraits(model.selection.multiple ? .isSelected : [])
                .help(model.selection.multiple ? "複数選択を終了" : "複数選択を開始")
                .disabled(model.busy)
                if model.library == .footage && model.chosen.count > 1 {
                    Text(TakeSummary(model.chosen).label).font(.callout).monospacedDigit().foregroundStyle(colors.blue)
                }
                if !model.chosen.isEmpty, (model.chosen.count == 1 || model.library == .materials), let chosen = model.selected {
                    if let take = chosen.take, MediaType(chosen.file) == .video {
                        Button { Task { await model.toggleRejected() } } label: {
                            Text("NG").fontWeight(.semibold)
                                .foregroundStyle(take.rejected ? colors.warning : colors.secondary)
                                .padding(.horizontal, 6).frame(height: 24)
                                .background(take.rejected ? colors.warning.opacity(0.14) : .clear, in: Capsule())
                        }
                        .disabled(model.busy)
                        .accessibilityAddTraits(take.rejected ? .isSelected : [])
                        .help(keys.help(take.rejected ? "NG を外す" : "NG にする", .reject))
                    }
                    Button { Task { await model.toggleFavorite() } } label: {
                        Image(systemName: model.chosen.allSatisfy(\.favorite) ? "star.fill" : "star")
                            .foregroundStyle(model.chosen.allSatisfy(\.favorite) ? colors.accent : colors.secondary)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .disabled(!model.canToggleFavorite)
                    .accessibilityLabel(model.chosen.allSatisfy(\.favorite) ? "お気に入りから外す" : "お気に入りに追加")
                    .help(model.chosen.allSatisfy(\.favorite) ? "お気に入りから外す" : "お気に入りに追加")
                }
                if !model.selection.multiple, let chosen = model.selectedRow, MediaType(chosen.file) == .image {
                    Button { model.enlargeSelection() } label: {
                        Label("拡大", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .help(keys.help("大きく表示", .preview))
                }
                if !model.selection.multiple, let chosen = model.selectedRow, [.audio, .video].contains(MediaType(chosen.file)) {
                    PlaybackControls(preview: model.preview, isVideo: MediaType(chosen.file) == .video,
                                     hint: keys.help("再生・一時停止", .preview), toggle: model.togglePlayback)
                }
                if model.busy { ProgressView().controlSize(.small) }
            }
            if model.canGoBack {
                Button { Task { await model.goBack() } } label: {
                    Label("戻る", systemImage: "chevron.left")
                }.disabled(model.busy).foregroundStyle(colors.accent)
            }
            if let message = keys.warning {
                Button { keys.editing = true } label: {
                    Label(message, systemImage: "keyboard")
                }
                    .foregroundStyle(colors.warning).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if model.visibleEditMessage != nil || model.canUndoEdit { editFeedback }
            if model.library == .materials {
                RegistrationNotice(model: model, keys: keys, colors: colors)
            }
            if let notice = model.fileOpeningNotice {
                Button { model.dismissFileOpeningNotice() } label: {
                    Label(notice, systemImage: "xmark.circle")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }.foregroundStyle(colors.warning)
            }
            if let notice = model.intakeNotice {
                Button { model.dismissIntakeNotice() } label: {
                    Label(notice, systemImage: "xmark.circle").font(.callout)
                }.foregroundStyle(colors.blue)
            }
            if model.library == .works {
                ExportStatus(model: model, colors: colors)
            }
            if model.library == .materials && model.watchUnavailable ||
                model.library == .footage && (model.footageWatchUnavailable || model.photoWatchUnavailable) {
                Text("自動検出を開始できません。手動で再読み込みしてください。")
                    .font(.callout).foregroundStyle(colors.warning)
            }
            if let conflicts = model.results[model.library]?.trashConflicts, !conflicts.isEmpty {
                Label("ゴミ箱へ移した原本の場所に別のファイルがあります。元の原本を確認してください：" +
                      conflicts.map(\.lastPathComponent).joined(separator: "、"), systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(colors.warning).fixedSize(horizontal: false, vertical: true)
                    .help(conflicts.map(\.path).joined(separator: "\n"))
            }
            if let warning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(colors.warning).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            if let progress = model.searchProgress {
                ProgressView(progress).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if items.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: model.library.icon).font(.largeTitle).foregroundStyle(colors.secondary)
                    if model.query != LibraryQuery() {
                        Text("条件に合う項目がありません")
                        Button("絞り込みを解除") { model.query = LibraryQuery() }.foregroundStyle(colors.blue)
                    } else if model.library == .works {
                        Text("完成動画から作品を登録できます")
                        Button("作品を追加") { model.editWork() }.foregroundStyle(colors.blue).disabled(model.busy)
                        if model.items.contains(where: { $0.work == nil }) {
                            Button("未登録の動画を見る") { model.query.workFilter = .candidates }
                        }
                    } else {
                        Text(!model.folders.configured(model.library) ? "フォルダが未設定です" : "表示する項目がありません")
                        Button("フォルダ設定を開く") { model.setup = true }.foregroundStyle(colors.blue)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        if model.library == .footage {
                            takeCollection
                        } else if model.library == .works {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: takeWidth), spacing: 12)], spacing: 14) {
                                ForEach(items) { item in
                                    WorkCard(item: item, revision: model.revision, video: model.original(item),
                                             colors: colors, active: chosenIDs.contains(item.id), multiple: model.selection.multiple,
                                             preview: model.preview, drag: drag(item)) { activate(item) }
                                        .contextMenu { bodyMenuRows(item) }.id(item.id)
                                }
                            }
                            .scrollTargetLayout().background(scrollReference).padding(.bottom, 14)
                        } else if model.query.type == .image {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: panel.compact ? 92 : 140), spacing: 12)], spacing: 14) {
                                ForEach(items) { item in
                                    if chosenIDs.contains(item.id), !groupImages.isEmpty {
                                        materialCell(item, active: true, grid: true)
                                            .modifier(GroupImageAction(compact: panel.compact) {
                                                Task {
                                                    if await model.groupImages(groupImages, representative: item.id) {
                                                        sidebarSettings.searching = false
                                                        if panel.compact { panel.details = true } else { model.showsDetails = true }
                                                    }
                                                }
                                            })
                                            .disabled(model.busy)
                                    } else {
                                        materialCell(item, active: chosenIDs.contains(item.id), grid: true)
                                    }
                                }
                            }
                            .scrollTargetLayout()
                            .background(scrollReference)
                            .padding(.bottom, 14)
                        } else {
                            LazyVStack(spacing: 7) {
                                ForEach(items) { item in
                                    materialCell(item, active: chosenIDs.contains(item.id), grid: false)
                                }
                            }
                            .scrollTargetLayout()
                            .background(scrollReference)
                            .padding(.bottom, 14)
                        }
                    }
                    .scrollPosition(id: $model.scrollID, anchor: .top)
                    .onChange(of: takeLayout) { _, _ in
                        if let selected {
                            DispatchQueue.main.async {
                                model.scrollID = selected
                                proxy.scrollTo(selected, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: model.revealID) { _, id in
                        if let id { proxy.scrollTo(id); model.revealID = nil }
                    }
                    .onChange(of: model.query, initial: true) { _, _ in
                        if let selected { proxy.scrollTo(selected) }
                    }
                    .onReceive(model.preview.$file) { file in
                        guard let file, MediaType(file) == .video,
                              let video = items.first(where: { model.original($0) == file }) else { return }
                        // 再生行の高さが変わった後で、映像とボタンを一緒に表示する。
                        DispatchQueue.main.async {
                            if model.preview.file == file { proxy.scrollTo(video.id, anchor: .center) }
                        }
                    }
                }
                .id((model.query.type?.rawValue ?? "") + model.library.rawValue)
            }
        }
        .padding(.horizontal, panel.compact ? 12 : 18).frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
    }

    private var warning: String? {
        if model.dragFailed { return model.dragFailureReason ?? "渡せない原本があります。接続と保存場所を確認してください。" }
        if let message = model.errorMessage { return message }
        if model.library == .materials, let result = model.results[.materials] {
            let missing = model.folders.materialPaths.filter { result.materialStates[$0] != .ready }
            if !missing.isEmpty {
                return missing.map { model.folders.displayName(for: $0) }.joined(separator: "・")
                    + "：接続または読み取り不可。台帳の記録を表示しています。"
            }
        }
        if model.library == .footage, let result = model.results[.footage] {
            let missing = [FolderRoot.footage, .photos].filter {
                result.state(for: $0) == .unavailable || result.state(for: $0) == .unreadable
            }
            if !missing.isEmpty { return missing.map(\.title).joined(separator: "・") + "：接続または読み取り不可。台帳の記録を表示しています。" }
        }
        switch model.results[model.library]?.state {
        case .unavailable: return "未接続または場所が不明です。台帳の記録を表示しています。"
        case .unreadable: return "読み取りに失敗しました。台帳の記録を表示しています。"
        default: return nil
        }
    }

    private func tile(_ item: Asset, active: Bool) -> some View {
        Button { activate(item) } label: {
            VStack(spacing: 6) {
                Group {
                    if model.originalUnavailable(item) {
                        colors.raised.overlay { Text("原本不在").foregroundStyle(colors.secondary) }
                    } else {
                        Picture(file: item.file, colors: colors, requireCanonical: item.library == .footage).id(model.revision)
                    }
                }
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(active ? colors.accent : colors.border, lineWidth: active ? 2 : 1))
                    .overlay(alignment: .topTrailing) {
                        if model.selection.multiple {
                            SelectionCheck(active: active, colors: colors).padding(7)
                        } else if active {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.accent)
                                .background(colors.base, in: Circle()).padding(7)
                        }
                    }
                HStack(spacing: 4) {
                    if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                    Text(item.displayName).lineLimit(1).truncationMode(.middle)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(item.file.lastPathComponent)
        .overlay { drag(item) }
        .contextMenu { bodyMenuRows(item) }
    }

    private func row(_ item: Asset, active: Bool) -> some View {
        let type = MediaType(item.file)
        return Button { activate(item) } label: {
            HStack(spacing: 11) {
                if type == .image {
                    Group {
                        if model.originalUnavailable(item) { Image(systemName: "photo").foregroundStyle(colors.secondary) }
                        else { Picture(file: item.file, colors: colors, requireCanonical: item.library == .footage).id(model.revision) }
                    }.frame(width: 40, height: 40)
                } else {
                    Image(systemName: type.icon).font(.title3)
                        .frame(width: 40, height: 40).foregroundStyle(type.tint(colors))
                        .background(colors.raised, in: RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.rowTitle).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if type == .project, let source = item.audioProjects.first {
                        Text(source.label).font(.caption).foregroundStyle(colors.secondary).lineLimit(1)
                    } else {
                        Text(item.library == .footage && type == .image ? "写真" : type.name).font(.caption).foregroundStyle(colors.secondary)
                    }
                }
                Spacer()
                if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                if model.selection.multiple { SelectionCheck(active: active, colors: colors) }
                else if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.accent) }
            }
            .padding(10).background(colors.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? colors.accent : colors.border,
                                                                      lineWidth: active ? 2 : 1))
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .overlay { drag(item) }
        .contextMenu { bodyMenuRows(item) }
    }

    private func openAppearance(_ link: AppearanceInWork) {
        panel.details = false
        sidebarSettings.searching = false
        Task { await model.follow(.works, id: link.work, version: link.id) }
    }

    private func detailAction(_ action: KeyAction, _ title: String, _ icon: String) -> some View {
        let shortcut = keys.label(action)
        return Button { perform(action) } label: {
            HStack(spacing: 6) {
                Label(title, systemImage: icon).foregroundStyle(colors.accent)
                Spacer(minLength: 0)
                if !shortcut.isEmpty {
                    Text(shortcut).font(.caption.monospaced().bold()).foregroundStyle(colors.text)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(colors.base, in: RoundedRectangle(cornerRadius: 5))
                }
            }.contentShape(Rectangle())
        }
        .help(keys.help(title, action)).disabled(model.busy)
    }

    @ViewBuilder
    private func speechDetails(_ item: Asset) -> some View {
        if item.speech != .notLinked {
            VStack(alignment: .leading, spacing: 6) {
                Text("セリフ").font(.caption.bold()).foregroundStyle(colors.secondary)
                if let body = item.speech.body {
                    Text(body).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else if let message = item.speech.message {
                    Text(message).font(.caption).foregroundStyle(colors.secondary)
                }
                Button {
                    Task { await model.copySpeech(item) }
                } label: {
                    Label("セリフをコピー", systemImage: "doc.on.doc")
                }.disabled(item.speech.body == nil || model.busy)
            }
        }
    }

    private func companionFileButton(_ file: URL, item: Asset, role: CompanionRole) -> some View {
        Button { model.revealDetailFile(item, file: file, kind: .candidate(role)) } label: {
            Label(file.lastPathComponent, systemImage: "folder")
                .lineLimit(1).truncationMode(.middle)
        }.help(file.lastPathComponent)
            .contextMenu {
                if let menu = model.detailFileMenu(item, file: file, kind: .candidate(role)) {
                    FileMenuRows(presentation: menu)
                }
            }
    }

    private func companionDetails(_ item: Asset) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("付属ファイル").font(.caption.bold()).foregroundStyle(colors.secondary)
            ForEach(item.companions, id: \.role) { relation in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(relation.role.label).font(.caption.bold())
                        if relation.needsReview {
                            Label("要確認", systemImage: "exclamationmark.triangle")
                                .font(.caption).foregroundStyle(colors.secondary)
                        } else if relation.choice == .excluded {
                            Text("関連解除").font(.caption).foregroundStyle(colors.secondary)
                        } else if relation.file == nil {
                            Text("なし").font(.caption).foregroundStyle(colors.secondary)
                        }
                    }
                    if let file = relation.file, !relation.needsReview {
                        CompanionFileLink(model: model, asset: item, bodyFile: item.file, role: relation.role,
                                          file: file, compact: panel.compact, colors: colors)
                    }
                    if relation.needsReview {
                        ForEach(relation.candidates, id: \.self) { file in
                            companionFileButton(file, item: item, role: relation.role).font(.caption)
                        }
                        if let file = relation.awaitingRestore {
                            Text("ゴミ箱からの復元待ち： " + file.lastPathComponent).font(.caption)
                        } else if case .selected(let file) = relation.choice, !relation.candidates.contains(file) {
                            Text("指定したファイルなし： " + file.lastPathComponent).font(.caption)
                        }
                    }
                    Menu("関連を編集") {
                        Button("自動判定に戻す") {
                            Task { await model.changeCompanion(for: item, role: relation.role, choice: .automatic) }
                        }
                        Button("関連を外す") {
                            Task { await model.changeCompanion(for: item, role: relation.role, choice: .excluded) }
                        }
                        ForEach(relation.candidates, id: \.self) { file in
                            Button(file.lastPathComponent + " を指定") {
                                Task { await model.changeCompanion(for: item, role: relation.role, choice: .selected(file)) }
                            }
                        }
                    }.disabled(model.busy)
                }
            }
        }
    }

    private var details: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text(model.library.title + "の詳細").font(.headline)
                if !model.chosen.isEmpty && model.library != .works {
                    if model.library == .materials {
                        if let target = model.quickTagTarget {
                            QuickTags(target: target, model: model, colors: colors)
                                .id(target.assets.map(\.id))
                            if model.chosenRows.count == 1, model.containsCollapsedGroup, let row = model.selectedRow {
                                Label("ドラッグは代表の1件 · " + row.displayName, systemImage: "square.stack")
                                    .font(.caption).foregroundStyle(colors.secondary).lineLimit(2)
                            }
                        }
                        if model.hasTagsToRepeat {
                            detailAction(.repeatTags, "追加  " + model.repeated.adding.joined(separator: "・"), "arrow.uturn.forward")
                        }
                        if model.chosen.count > 1 { detailAction(.materialTags, "タグをまとめて編集", "tag") }
                    }
                    detailAction(.materialInfo, "素材情報を編集", "square.and.pencil")
                    if model.library == .materials {
                        ProductionAction(model: model, colors: colors)
                    }
                }
                if !model.chosen.isEmpty && (model.selection.multiple || model.chosen.count > 1 || model.containsCollapsedGroup) {
                    if model.library == .footage {
                        Text(TakeSummary(model.chosen).label).font(.title3.bold()).monospacedDigit()
                    } else {
                        Text("\(model.chosen.count) 件を選択中").font(.title3.bold())
                    }
                    if model.containsCollapsedGroup {
                        ForEach(model.chosenRows.filter { model.materialProjection?.collapsed[$0.id] != nil }) { row in
                            HStack {
                                Text(model.materialProjection?.memberships[row.id]?.title ?? row.rowTitle)
                                Spacer()
                                Button("組の選択を外す") { model.removeSelection(row.id) }
                            }.font(.callout)
                        }
                    }
                    ForEach(model.chosen) { item in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Label(item.rowTitle, systemImage: MediaType(item.file).icon)
                                    .lineLimit(1).truncationMode(.middle).help(model.original(item).path)
                                if let version = model.version(for: item) {
                                    Text(version.name + " · " + version.video.lastPathComponent)
                                        .font(.caption).lineLimit(1).truncationMode(.middle)
                                    Text(item.workFileGroup(for: version.video)?.label ?? "動画のみ")
                                        .font(.caption).lineLimit(1).truncationMode(.middle)
                                }
                            }
                            Spacer(minLength: 1)
                            if model.chosenRows.contains(where: { $0.id == item.id }) && model.materialProjection?.collapsed[item.id] == nil {
                                Button { model.removeSelection(item.id) } label: {
                                    Image(systemName: "minus.circle").foregroundStyle(colors.secondary)
                                }.accessibilityLabel(item.rowTitle + " を選択から外す")
                            }
                        }
                    }
                } else if let item = model.selected, model.library == .works {
                    WorkDetails(model: model, openUsage: { review in
                        panel.details = false
                        model.openHistory(item, review: review)
                    }, editVersion: { version in
                        panel.details = false
                        model.preview.stop()
                        model.versionSession = VersionSession(item, version: version, items: model.items)
                    }, item: item, colors: colors, compact: panel.compact) {
                        panel.details = false
                        model.editWork(item)
                    }
                } else if let item = model.selected {
                    let type = MediaType(item.file)
                    if type == .image {
                        if model.originalUnavailable(item) {
                            Text("原本不在").foregroundStyle(colors.warning)
                        } else {
                            Button { model.enlargeSelection() } label: {
                                Picture(file: item.file, colors: colors, requireCanonical: item.library == .footage)
                                    .id(model.revision).aspectRatio(1, contentMode: .fit)
                            }.accessibilityLabel("画像を拡大")
                        }
                    }
                    Text(item.rowTitle).font(.title3.bold()).textSelection(.enabled)
                    field("種類", type.name + "  ·  " + item.file.pathExtension.uppercased())
                    field("保存場所", item.file.deletingLastPathComponent().lastPathComponent)
                        .help(item.file.deletingLastPathComponent().path)
                    rule
                    if model.library == .materials, let project = item.audioProjects.first {
                        ProductionDetails(item: item, project: project, model: model, colors: colors)
                        rule
                    }
                    if !item.companions.isEmpty {
                        if model.library == .materials { speechDetails(item) }
                        companionDetails(item).id("file-context-companions")
                    }
                    if let individual = RegisteredMaterialDetails.individual(in: model.library, selection: model.selection,
                        visible: model.visible, projection: model.materialProjection) {
                        let snapshot = RegisteredMaterialDetails(individual)
                        RegisteredDetailFields(snapshot: snapshot, colors: colors, search: { value in
                            if model.followDetail(snapshot, value: value) {
                                input.focused = false
                                input.transferBreakdown = nil
                                sidebarSettings.searching = false
                                panel.details = false
                            }
                        }, open: { value in
                            guard model.currentRegisteredDetails(snapshot)?.contains(value) == true,
                                  let url = value.url else { return }
                            openURL(url)
                        }, copy: { value in
                            guard model.currentRegisteredDetails(snapshot)?.contains(value) == true else { return }
                            _ = CreditCopy.put(value.text, on: .general)
                        }).disabled(model.busy)
                    }
                    if let take = item.take {
                        field("解像度", take.resolution?.label ?? "不明")
                        field(take.photoDateSource?.label ?? "撮影日時", take.recorded?.formatted(date: .numeric, time: .standard) ?? "不明")
                        if !take.label.name.isEmpty { field("撮影グループ", take.label.name) }
                        if !take.label.note.isEmpty { field("共通メモ", take.label.note) }
                    }
                    if model.library == .materials {
                        detailAction(.materialWorks, "使用作品 · \(item.appearances.count) 件", "film")
                    } else {
                        if !item.appearances.isEmpty {
                            Text("使用作品").font(.caption.bold()).foregroundStyle(colors.secondary)
                        }
                    }
                    ForEach(item.appearances) { link in
                        Button { openAppearance(link) } label: {
                            WorkLink(link: link, colors: colors)
                        }.disabled(model.busy)
                    }
                } else { Text("選択なし").foregroundStyle(colors.secondary) }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }
        .onAppear { focusCompanionDetails(proxy) }
        .onChange(of: input.relatedFocus) { _, _ in focusCompanionDetails(proxy) }
        }
    }

    private func focusCompanionDetails(_ proxy: ScrollViewProxy) {
        guard let token = input.relatedFocus else { return }
        DispatchQueue.main.async {
            guard input.relatedFocus == token else { return }
            proxy.scrollTo("file-context-companions", anchor: .top)
            input.relatedFocus = nil
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.caption).foregroundStyle(colors.secondary)
            Text(value).textSelection(.enabled)
        }
    }

    private var editFeedback: some View {
        HStack {
            if let message = model.visibleEditMessage {
                Button { model.editMessage = nil } label: {
                    Label(message, systemImage: "xmark.circle").lineLimit(1)
                }
            }
            Spacer()
            if model.canUndoEdit, let last = model.undoStack.last {
                Button(keys.help("取り消す", .undoEdit)) { perform(.undoEdit) }
                    .help(last.label).disabled(model.busy)
            }
        }.font(.callout).foregroundStyle(colors.blue)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if panel.compact {
                Button { panel.hide() } label: {
                    Label("隠す", systemImage: "chevron.down")
                }
                .help(keys.help("隠して戻る", .call))
            } else {
                ForEach(Appearance.allCases, id: \.self) { mode in
                    Button { appearance = mode } label: {
                        Image(systemName: mode.icon).frame(width: 32, height: 25)
                            .background(appearance == mode ? colors.raised : .clear, in: RoundedRectangle(cornerRadius: 5))
                    }
                    .accessibilityLabel(mode.title).help(mode.title)
                    .accessibilityAddTraits(appearance == mode ? .isSelected : [])
                }
                Text(appearance.title).font(.caption)
            }
            Spacer()
            if panel.compact && sidebarSettings.searching {
                Text(keys.help("検索条件", .conditions))
            } else {
                let plan = transferPlan()
                transferHandle(false, plan: plan)
                transferHandle(true, plan: plan)
                ContextMenuButton(enabled: !model.busy && !model.chosen.isEmpty,
                                  presentation: { bodyFileMenu() })
                    .frame(width: 25, height: 28)
            }
            if model.lastTrashBatch != nil {
                Button {
                    input.focused = false
                    panel.details = false
                    input.transferBreakdown = nil
                    Task { await model.prepareRestoreTrash() }
                } label: {
                    Image(systemName: "arrow.uturn.backward.circle").frame(width: 25, height: 28)
                }
                .accessibilityLabel("直前の移動を戻す…").help("直前の移動を戻す…")
                .disabled(!model.canRestoreTrash)
            }
            Spacer()
            if !panel.compact {
                Text(keys.help("詳細", .details))
            } else {
                Text(keys.label(.call))
            }
        }
        .font(.callout).foregroundStyle(colors.secondary)
        .padding(.horizontal, 18).frame(height: 40).background(colors.surface)
    }
}
