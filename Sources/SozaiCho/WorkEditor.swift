import SozaiCore
import SwiftUI

@MainActor
final class WorkSession: ObservableObject, Identifiable {
    let video: URL
    let editing: Int64?
    @Published var info: WorkInfo
    @Published var error: String?
    @Published var saving = false

    init(video: URL, item: Asset?) {
        self.video = video
        editing = item?.work == nil ? nil : item?.id
        info = item?.work ?? WorkInfo(video: video)
    }

    static func choose(_ prompt: String, multiple: Bool = false, folders: Bool = false) -> [URL] {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = folders
        dialog.allowsMultipleSelection = multiple
        dialog.prompt = prompt
        return dialog.runModal() == .OK ? dialog.urls : []
    }
}

struct WorkEditor: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var session: WorkSession

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(session.editing == nil ? "作品を追加" : "作品を編集").font(.title2.bold())
            Label(session.video.lastPathComponent, systemImage: "film")
                .help(session.video.path).lineLimit(1).truncationMode(.middle)
            TextField("作品名", text: $session.info.name).accessibilityLabel("作品名")
            TextField("制作メモ", text: $session.info.memo, axis: .vertical).lineLimit(2...4)
            HStack {
                TextField("編集プロジェクト名・保管先", text: $session.info.project)
                Button("選ぶ…") {
                    if let url = WorkSession.choose("保管先を選択", folders: true).first {
                        session.info.project = url.path
                    }
                }.accessibilityLabel("編集プロジェクトの保管先を選択")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Button("サムネイルを選ぶ…") {
                            guard let url = WorkSession.choose("画像を選択").first else { return }
                            guard MediaType(url) == .image else { session.error = "画像を選んでください"; return }
                            session.info.cover = url
                            session.error = nil
                        }
                        if let cover = session.info.cover {
                            Text(cover.lastPathComponent).lineLimit(1).help(cover.path)
                            Button("自動に戻す") { session.info.cover = nil }
                        } else { Text("動画の代表画像").foregroundStyle(.secondary) }
                    }
                    Divider()
                    links("字幕", $session.info.subtitles)
                    links("関連ファイル", $session.info.related)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("保管場所を記録します。動画や関連ファイルは元の場所に残ります。")
                .foregroundStyle(.secondary).font(.callout)
            if let error = session.error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("キャンセル") { model.workSession = nil }.keyboardShortcut(.cancelAction)
                Button("保存") { Task { await model.saveWork(session) } }
                    .disabled(model.busy).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 480, height: 496)
        .buttonStyle(.automatic).textFieldStyle(.roundedBorder)
        .disabled(session.saving).interactiveDismissDisabled(session.saving)
    }

    private func links(_ name: String, _ urls: Binding<[URL]>) -> some View {
        VStack(alignment: .leading) {
            Button(name + "を追加…") {
                for file in WorkSession.choose(name + "を追加", multiple: true) where !urls.wrappedValue.contains(file) {
                    urls.wrappedValue.append(file)
                }
            }
            ForEach(urls.wrappedValue, id: \.self) { url in
                HStack {
                    Text(url.lastPathComponent).lineLimit(1).help(url.path)
                    Spacer()
                    Button("関連を外す") { urls.wrappedValue.removeAll { $0 == url } }
                }
            }
        }
    }
}

struct WorkCard: View {
    private struct PosterRequest: Equatable {
        let file: URL
        let cover: URL?
        let revision: Int
    }

    let item: Asset
    let revision: Int
    let video: URL
    let colors: Palette
    let active: Bool
    let multiple: Bool
    @ObservedObject var preview: PreviewPlayer
    let drag: DragSource
    let select: () -> Void
    @StateObject private var poster = PosterState()

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 7) {
                colors.raised.aspectRatio(16/9, contentMode: .fit)
                    .overlay {
                        if preview.file == video {
                            PlaybackSurface(player: preview.player).background(.black)
                        } else if let cover = item.availableWorkCover {
                            Picture(file: cover, colors: colors).id(revision)
                        } else if let image = poster.poster?.image {
                            Image(decorative: image, scale: 1).resizable().scaledToFit()
                        } else {
                            Image(systemName: poster.failed ? "exclamationmark.triangle" : "film")
                        }
                    }.clipShape(RoundedRectangle(cornerRadius: 7))
                    .overlay(alignment: .topTrailing) {
                        if multiple { SelectionCheck(active: active, colors: colors).padding(6) }
                    }
                HStack {
                    if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                    Text(item.rowTitle).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                }
                if let group = item.workFileGroup(for: video) {
                    HStack(spacing: 4) {
                        if let version = item.versions.first(where: { $0.video == video }) {
                            Text(version.name).lineLimit(1)
                        }
                        Text(group.label).foregroundStyle(group.relation.needsReview ? colors.warning : colors.blue)
                    }.font(.caption.bold())
                }
                Text(item.work == nil ? "未登録 · " + item.file.deletingLastPathComponent().lastPathComponent
                     : "\(item.versions.count) 版  ·  " + (item.versions.first { $0.video == video }?.history.summary ?? "履歴未登録"))
                    .lineLimit(1)
                    .foregroundStyle(colors.secondary).font(.caption)
            }
            .padding(9).background(colors.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(active ? colors.accent : colors.border, lineWidth: active ? 2 : 1))
            .contentShape(Rectangle())
        }
        .task(id: PosterRequest(file: video, cover: item.availableWorkCover, revision: revision)) {
            if item.availableWorkCover == nil { await poster.load(video) }
            else { poster.poster = nil }
        }
        .help(video.path)
        .accessibilityAddTraits(active ? .isSelected : [])
        .overlay { drag }
    }
}

struct WorkDetails: View {
    @ObservedObject var model: LibraryModel
    let openUsage: (Bool) -> Void
    let editVersion: (WorkVersion?) -> Void
    let item: Asset
    let colors: Palette
    let compact: Bool
    let edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.rowTitle).font(.title3.bold()).textSelection(.enabled)
            Button(action: edit) {
                Label(item.work == nil ? "作品として登録" : "作品を編集", systemImage: "square.and.pencil")
                    .foregroundStyle(colors.accent)
            }
            if item.work == nil {
                attachment("完成動画 · " + item.file.deletingLastPathComponent().lastPathComponent, item.file)
                if let group = item.workFileGroup(for: item.file), group.relation.needsReview {
                    Text("DRT 要確認").font(.caption.bold()).foregroundStyle(colors.warning)
                    ForEach(group.relation.candidates, id: \.self) { attachment("候補", $0) }
                }
            }
            if let work = item.work {
                VersionControls(model: model, item: item, colors: colors, compact: compact, edit: editVersion).disabled(model.busy)
                if let version = model.version(for: item) {
                    Button { openUsage(true) } label: {
                        Label("公開前チェック", systemImage: "checklist")
                    }.foregroundStyle(colors.blue)
                    Button { openUsage(false) } label: {
                        Label("使用素材を開く", systemImage: "list.bullet.rectangle")
                    }.foregroundStyle(colors.accent)
                    UsageSummary(history: version.history, colors: colors) { id in
                        Task { await model.followUsage(id) }
                    }.disabled(model.busy)
                }
                Text("編集プロジェクト").font(.caption.bold()).foregroundStyle(colors.secondary)
                Text(work.hasProject ? work.project : "保管先未登録").textSelection(.enabled)
                if !item.audioProjects.isEmpty {
                    Text("音声の編集元").font(.caption.bold()).foregroundStyle(colors.secondary)
                    ForEach(item.audioProjects) { source in
                        Button { Task { await model.follow(.materials, id: source.id) } } label: {
                            Label(source.format.rawValue + " · " + source.file.lastPathComponent, systemImage: "doc")
                                .foregroundStyle(colors.blue).lineLimit(2)
                        }.help(source.file.path).disabled(model.busy)
                    }
                }
                if !work.memo.isEmpty {
                    Text("制作メモ").font(.caption.bold()).foregroundStyle(colors.secondary)
                    Text(work.memo).textSelection(.enabled)
                }
                if let cover = work.cover { attachment("サムネイル", cover) }
                ForEach(work.subtitles, id: \.self) { attachment("字幕", $0) }
                ForEach(work.related, id: \.self) { attachment("関連", $0) }
            }
        }
    }

    private func attachment(_ name: String, _ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.caption.bold()).foregroundStyle(colors.secondary)
            if item.workTrashPending.contains(url) {
                Label(url.lastPathComponent + " · 復元待ち", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(colors.warning).help(url.path)
            } else {
                let kind: DetailFileKind = item.work == nil ? (url == item.file ? .body : .candidate(.drt)) : .workAttachment
                Button {
                    model.revealDetailFile(item, file: url, kind: kind)
                } label: {
                    Label(url.lastPathComponent, systemImage: "folder").foregroundStyle(colors.blue)
                }.help(url.path)
                    .contextMenu {
                        if let menu = model.detailFileMenu(item, file: url, kind: kind) {
                            FileMenuRows(presentation: menu)
                        }
                    }
            }
        }
    }
}
