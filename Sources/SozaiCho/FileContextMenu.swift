import SozaiCore
import SwiftUI

@MainActor
struct MacFileOpeningWorkspace: FileOpeningWorkspace {
    func defaultApplication(for file: URL) -> URL? { NSWorkspace.shared.urlForApplication(toOpen: file) }
    func applications(for file: URL) -> [URL] { NSWorkspace.shared.urlsForApplications(toOpen: file) }
    func reveal(_ files: [URL]) { NSWorkspace.shared.activateFileViewerSelecting(files) }
    func open(_ file: URL, in application: URL) async throws {
        // 明示された起動先をこの操作だけに使う。既定の関連付けには触れない。
        let configuration = NSWorkspace.OpenConfiguration()
        _ = try await NSWorkspace.shared.open([file], withApplicationAt: application, configuration: configuration)
    }
}

@MainActor
final class ApplicationOpenSession: ObservableObject, Identifiable {
    let plan: FileOpeningPlan
    let applications: [URL]
    let validate: () -> Bool
    let materialGroupClaims: MaterialGroupClaims?
    @Published var selected: URL?
    @Published var opening = false

    init(plan: FileOpeningPlan, applications: [URL], materialGroupClaims: MaterialGroupClaims? = nil, validate: @escaping () -> Bool) {
        self.plan = plan
        self.applications = applications
        self.validate = validate
        self.materialGroupClaims = materialGroupClaims
    }
}

struct ApplicationOpenPicker: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var session: ApplicationOpenSession

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("このアプリケーションで開く").font(.title2.bold())
            Text("\(session.plan.files.count) ファイル").font(.headline)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(session.plan.files, id: \.path) { file in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.lastPathComponent)
                            Text(file.path).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 110)
            if !session.plan.unavailable.isEmpty {
                Text("読み取れない原本は開きません： " + session.plan.unavailable.map(\.lastPathComponent).joined(separator: "、"))
                    .font(.callout).foregroundStyle(.orange)
            }
            if session.applications.isEmpty {
                Text("対応する共通のアプリケーションがありません。").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(session.applications, id: \.self) { app in
                            Button {
                                session.selected = app
                            } label: {
                                HStack {
                                    Image(systemName: session.selected == app ? "checkmark.circle.fill" : "circle")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(FileManager.default.displayName(atPath: app.path))
                                        Text(app.path).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(session.selected == app ? .isSelected : [])
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 220)
            }
            Text("今回だけ選んだアプリで開きます。既定の設定は変更しません。").font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("キャンセル") { model.applicationOpenSession = nil }.keyboardShortcut(.cancelAction)
                Button("開く") { Task { await model.confirmApplicationOpen(session) } }
                    .disabled(session.selected == nil || session.opening)
            }
        }
        .padding(24).frame(width: 460)
        .buttonStyle(.automatic).disabled(session.opening).interactiveDismissDisabled(session.opening)
    }
}

extension LibraryModel {
    func fileContextTargets(_ request: BodyFileContext) -> [Asset]? {
        guard !busy, trashSession == nil, restoreTrashSession == nil else { return nil }
        return request.currentTargets(library: library, selection: selection, visible: visible, activeVersions: activeVersions, projection: materialProjection)
    }

    /// 通常の再生を伴う行操作ではなく、メニュー操作の対象だけを選ぶ。
    func adoptFileContextTargets(_ request: BodyFileContext, action: FileContextAction) -> Bool {
        guard library == request.library,
              let next = request.adoptedSelection(for: action, selection: selection,
                                                  visible: visible, activeVersions: activeVersions, projection: materialProjection) else { return false }
        if next.multiple != selection.multiple || next.items(in: visible).map(\.id) != chosenRows.map(\.id) {
            selection = next
        }
        return true
    }

    func validatedDetailFile(_ request: DetailFileContext) -> Bool {
        guard library == request.library, chosen.count == 1, let item = selected,
              request.matches(item: item, activeVersion: activeVersions[item.id]) else { return false }
        // 確定済み付属は、受け渡しと同じ現在の関連照合を通す。
        if case .confirmed(let role) = request.kind {
            if role == .drt {
                return TransferPlan.verifiedWorkDRT(asset: item, video: request.body, file: request.file,
                    context: results[.works]?.workTransferContext, folders: folders) == [request.file]
            }
            return TransferPlan.verifiedCompanion(asset: item, role: role, file: request.file,
                context: results[library]?.transferContext, folders: folders) == [request.file]
        }
        return true
    }

    func fileOpeningPlan(_ files: [URL], library: Library, rows: [Int64] = []) -> FileOpeningPlan {
        // 管理先の走査が失敗したときは、古い台帳表示からその管理先のファイルを開かない。
        var unavailable = Set(files.filter { file in
            guard let root = folders.ownerRoot(of: file.path), root.library == library else { return false }
            if root == .materials, let path = folders.location(of: file.path)?.path {
                return results[library]?.materialStates[path] != .ready
            }
            return results[library]?.state(for: root) != .ready
        })
        if library == .materials, let materialProjection {
            let blocked = Set(materialProjection.groups.flatMap(\.members).filter(materialProjection.isUnavailable).map(\.file))
            unavailable.formUnion(files.filter { blocked.contains($0) })
        }
        let group = rows.count == 1 && materialProjection?.collapsed[rows[0]] != nil
            ? materialProjection?.headers[rows[0]] : nil
        return FileOpeningPlan(files: files, unavailable: unavailable, collapsedGroup: group)
    }

    func detailFileMenu(_ item: Asset, file: URL, kind: DetailFileKind) -> FileMenuPresentation? {
        guard !busy, let request = DetailFileContext(item: item, activeVersion: activeVersions[item.id], file: file, kind: kind)
        else { return nil }
        let plan = fileOpeningPlan([request.file], library: request.library)
        return FileMenuPresentation(title: file.lastPathComponent, actions: request.actions) { action in
            self.runFileAction(action, plan: plan, validate: { self.validatedDetailFile(request) })
        }
    }

    func revealDetailFile(_ item: Asset, file: URL, kind: DetailFileKind) {
        guard let menu = detailFileMenu(item, file: file, kind: kind) else {
            reportFileActionError("表示中の原本または関連が変わりました。改めて確認してください。")
            return
        }
        menu.perform(.finder)
    }

    func runFileAction(_ action: FileContextAction, plan: FileOpeningPlan, materialGroupClaims: MaterialGroupClaims? = nil, validate: @escaping () -> Bool) {
        guard !busy, applicationOpenSession == nil, validate() else {
            reportFileActionError("表示中の原本または関連が変わりました。改めて確認してください。")
            return
        }
        switch action {
        case .openWith:
            let choices = plan.applications(using: MacFileOpeningWorkspace())
            applicationOpenSession = ApplicationOpenSession(plan: plan, applications: choices, materialGroupClaims: materialGroupClaims, validate: validate)
        case .finder, .openDefault:
            let mode: FileOpeningMode = action == .finder ? .finder : .defaultApplication
            Task { await executeFileOpening(plan, mode: mode, materialGroupClaims: materialGroupClaims, validate: validate) }
        default: break
        }
    }

    func confirmApplicationOpen(_ session: ApplicationOpenSession) async {
        guard applicationOpenSession === session, !session.opening, let app = session.selected else { return }
        session.opening = true
        defer { session.opening = false; applicationOpenSession = nil }
        await executeFileOpening(session.plan, mode: .application(app), materialGroupClaims: session.materialGroupClaims, validate: session.validate)
    }
}
