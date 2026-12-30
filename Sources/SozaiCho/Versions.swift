import SozaiCore
import SwiftUI

@MainActor
final class VersionSession: ObservableObject, Identifiable {
    let work: Asset
    let version: WorkVersion?
    let candidates: [Asset]
    @Published var file: URL?
    @Published var name: String
    var timelineEdited = false
    @Published var timeline: URL? { didSet { timelineEdited = true } }
    @Published var error: String?
    @Published var saving = false

    init(_ work: Asset, version: WorkVersion?, items: [Asset]) {
        self.work = work
        self.version = version
        candidates = items.filter { $0.work == nil }
        file = version?.video
        timeline = version?.drt
        name = version?.name ?? ""
    }
}

struct VersionEditor: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var session: VersionSession

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(session.version == nil ? "版を追加" : "版を編集").font(.title2.bold())
            Text(session.work.rowTitle).lineLimit(1)
            if session.version == nil {
                HStack {
                    Menu("未登録の動画から選択") {
                        ForEach(session.candidates) { item in
                            Button(item.file.deletingLastPathComponent().lastPathComponent + " / " + item.file.lastPathComponent) {
                                session.file = item.file
                            }.help(item.file.path)
                        }
                    }.disabled(session.candidates.isEmpty)
                    Button("ほかの動画…") { if let url = WorkSession.choose("完成動画を選択").first { session.file = url } }
                }
            }
            if let file = session.file { Text(file.path).font(.caption).textSelection(.enabled).lineLimit(3).truncationMode(.middle) }
            TextField("版の名前（例　ショート版）", text: $session.name).textFieldStyle(.roundedBorder)
            Divider()
            HStack {
                Button("完成版 DRT を選ぶ…") {
                    if let file = WorkSession.choose("完成版 DRT を選択").first { session.timeline = file }
                }
                if session.timeline != nil { Button("関連を外す") { session.timeline = nil } }
            }
            Text(session.timeline?.path ?? "完成版 DRT なし").font(.callout).textSelection(.enabled)
                .lineLimit(3).truncationMode(.middle).foregroundStyle(.secondary)
            Text("この版のタイムラインだけを選びます。使い回し用の DRT とプロジェクトの保管先は別に管理します。")
                .font(.callout).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            if let error = session.error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("キャンセル") { model.versionSession = nil }.keyboardShortcut(.cancelAction)
                Button("保存") { Task { await model.saveVersion(session) } }
                    .keyboardShortcut(.defaultAction).disabled(model.busy || session.file == nil)
            }
        }
        .padding(24).frame(width: 458).buttonStyle(.automatic)
        .disabled(session.saving).interactiveDismissDisabled(session.saving)
    }
}

@MainActor
private final class VideoProperties: ObservableObject {
    @Published var text = ""
    func load(_ file: URL) async {
        text = "確認中…"
        do {
            let info = try await VideoInfo.read(file)
            guard !Task.isCancelled else { return }
            text = "\(info.width) × \(info.height)  ·  \(MediaTime.label(info.seconds))"
        } catch { if !Task.isCancelled { text = "動画情報を取得できません" } }
    }
}

struct VersionControls: View {
    @ObservedObject var model: LibraryModel
    let item: Asset
    let colors: Palette
    let compact: Bool
    let edit: (WorkVersion?) -> Void
    @StateObject private var properties = VideoProperties()

    var body: some View {
        if let current = model.version(for: item) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("完成動画 \(item.versions.count) 本").font(.caption.bold()).foregroundStyle(colors.secondary)
                    Spacer()
                    Button("＋ 版を追加") { edit(nil) }.foregroundStyle(colors.accent)
                }
                ForEach(item.versions) { version in
                    Button {
                        model.activeVersions[item.id] = version.id
                    } label: {
                        HStack {
                            Image(systemName: current.id == version.id ? "checkmark.circle.fill" : "circle")
                            Text(version.name).lineLimit(1)
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.help(version.video.path).foregroundStyle(current.id == version.id ? colors.accent : colors.text)
                        .accessibilityAddTraits(current.id == version.id ? .isSelected : [])
                }
                Text(properties.text).font(.caption.monospacedDigit())
                    .task(id: current.video) { await properties.load(current.video) }.id(model.revision)
                Text("この版のファイル").font(.caption.bold()).foregroundStyle(colors.secondary)
                reveal(current.video)
                if let group = item.workFileGroup(for: current.video) {
                    if group.relation.needsReview {
                        Text(group.relation.awaitingRestore == nil ? "DRT 要確認" : "DRT 復元待ち")
                            .font(.caption.bold()).foregroundStyle(colors.warning)
                        if let drt = group.recordedDRT {
                            if group.relation.awaitingRestore == drt {
                                Text(drt.lastPathComponent).font(.caption).foregroundStyle(colors.warning).help(drt.path)
                            } else { reveal(drt) }
                        }
                        ForEach(group.relation.candidates.filter { $0 != group.recordedDRT }, id: \.self) { reveal($0) }
                    } else if let drt = group.relation.file {
                        CompanionFileLink(model: model, asset: item, bodyFile: current.video, role: .drt,
                                          file: drt, compact: compact, colors: colors)
                    } else { Text("完成版 DRT なし").font(.caption).foregroundStyle(colors.secondary) }
                } else { Text("DRT 要確認").font(.caption).foregroundStyle(colors.warning) }
                Button("この版を編集") { edit(current) }.foregroundStyle(colors.accent)
            }
        }
    }

    private func reveal(_ file: URL) -> some View {
        let kind: DetailFileKind = model.original(item) == file ? .body : .candidate(.drt)
        return Button { model.revealDetailFile(item, file: file, kind: kind) } label: {
            Label(file.lastPathComponent, systemImage: "folder").foregroundStyle(colors.blue)
        }.help(file.path)
            .contextMenu {
                if let menu = model.detailFileMenu(item, file: file, kind: kind) {
                    FileMenuRows(presentation: menu)
                }
            }
    }
}
