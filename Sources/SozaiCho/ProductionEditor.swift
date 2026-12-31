import SozaiCore
import SwiftUI

extension AudioProject {
    var label: String {
        production.isEmpty ? format.rawValue : format.rawValue + " · " + (work == nil ? "制作中　" : "") + production
    }
}

struct ProductionSession: Identifiable {
    let id = UUID()
    let targets: [Asset]
    let claims: MaterialGroupClaims?
    var editingAudio: Bool { targets.first.map { MediaType($0.file) == .audio } == true }
    var title: String { editingAudio ? "音声の編集元" : "制作作品" }
}

struct ProductionAction: View {
    @ObservedObject var model: LibraryModel
    let colors: Palette

    var body: some View {
        let targets = model.chosen
        if let first = targets.first, [.audio, .project].contains(MediaType(first.file)),
           targets.allSatisfy({ MediaType($0.file) == MediaType(first.file) }) {
            Button {
                model.preview.stop()
                model.productionSession = ProductionSession(targets: targets,
                    claims: model.materialProjection?.claims(for: model.chosenRows))
            } label: {
                Label(MediaType(first.file) == .audio ? "編集元を設定…" : "制作作品を設定…",
                      systemImage: "link").foregroundStyle(colors.blue)
            }.disabled(model.busy || targets.contains(where: model.originalUnavailable))
        }
    }
}

@MainActor
private final class ProductionForm: ObservableObject {
    @Published var search = ""
    @Published var draft = ""
    @Published var works: [ProductionWork] = []
    @Published var error: String?
}

struct ProductionEditor: View {
    let session: ProductionSession
    @ObservedObject var model: LibraryModel
    @StateObject private var form = ProductionForm()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(session.title).font(.title2.bold())
            Text(session.targets.count == 1 ? session.targets[0].rowTitle : "選択中の \(session.targets.count) 件にまとめて設定")
                .lineLimit(2).truncationMode(.middle)
            if !session.editingAudio {
                HStack {
                    TextField("制作中の仮題", text: $form.draft)
                    Button("仮題で保存") { save(.draft(form.draft)) }
                        .disabled(form.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text("完成後は下の一覧から作品を選べます。").font(.callout).foregroundStyle(.secondary)
            }
            TextField(session.editingAudio ? "ソフト名・作品名・ファイル名で絞り込み" : "登録済みの作品を検索", text: $form.search)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if session.editingAudio { sourceList } else { workList }
                }
            }.frame(minHeight: 140, idealHeight: 245)
            if let error = form.error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("キャンセル") { model.productionSession = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                if hasLink {
                    Button("関連を解除") { save(session.editingAudio ? .source(nil) : .clearProduction) }
                }
            }
        }
        .task {
            if !session.editingAudio, let catalog = model.catalog {
                if let source = session.targets.first?.audioProjects.first { form.draft = source.draft }
                do { form.works = try await catalog.productionWorks() }
                catch { form.error = "作品を読み込めませんでした。" }
            }
        }
        .padding(22).frame(minWidth: 410, idealWidth: 490, maxWidth: 640)
        .disabled(model.busy).interactiveDismissDisabled(model.busy)
    }

    private var hasLink: Bool {
        session.targets.contains { item in
            guard let source = item.audioProjects.first else { return false }
            return session.editingAudio || !source.production.isEmpty
        }
    }

    @ViewBuilder private var sourceList: some View {
        let sources = model.items.filter { item in
            guard MediaType(item.file) == .project, let source = item.audioProjects.first else { return false }
            return form.search.isEmpty || (source.label + " " + item.file.path + " " + item.tags).localizedCaseInsensitiveContains(form.search)
        }
        if sources.isEmpty {
            Text("編集元が見つかりません。プロジェクトファイルのある場所を「フォルダ設定」で追加できます。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(sources) { item in
            if let source = item.audioProjects.first {
                row(source.label, file: item.file, selected: session.targets.allSatisfy { $0.audioProjects.first?.id == source.id }) {
                    save(.source(item))
                }.disabled(model.originalUnavailable(item))
            }
        }
    }

    @ViewBuilder private var workList: some View {
        let visible = form.works.filter { form.search.isEmpty || ($0.name + " " + $0.video.path).localizedCaseInsensitiveContains(form.search) }
        if visible.isEmpty { Text("該当する作品はありません。").foregroundStyle(.secondary) }
        ForEach(visible) { work in
            row(work.name, file: work.video, selected: session.targets.allSatisfy { $0.audioProjects.first?.work?.id == work.id }) {
                save(.work(work))
            }
        }
    }

    private func row(_ title: String, file: URL, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(file.path).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Image(systemName: selected ? "checkmark" : "chevron.right").foregroundStyle(.secondary)
            }.padding(.vertical, 9).contentShape(Rectangle())
        }.buttonStyle(.plain).help(file.path)
    }

    private func save(_ change: ProductionChange) {
        Task {
            do { try await model.saveProduction(session, change: change) }
            catch { form.error = "設定できませんでした。選択と原本の場所を確認し、もう一度開いてください。" }
        }
    }
}

struct ProductionDetails: View {
    let item: Asset
    let project: AudioProject
    @ObservedObject var model: LibraryModel
    let colors: Palette

    var body: some View {
        let isProject = item.id == project.id
        VStack(alignment: .leading, spacing: 9) {
            Text(isProject ? "制作作品" : "音声の編集元").font(.caption.bold()).foregroundStyle(colors.secondary)
            if let work = project.work {
                Button { Task { await model.follow(.works, id: work.id) } } label: {
                    Label(work.name, systemImage: "film").foregroundStyle(colors.blue)
                }
            } else if !project.draft.isEmpty {
                Text("制作中 · " + project.draft)
            } else if isProject { Text("未設定").foregroundStyle(colors.secondary) }
            if !isProject {
                Button { Task { await model.follow(.materials, id: project.id) } } label: {
                    Label(project.format.rawValue + " · " + project.file.lastPathComponent, systemImage: "doc")
                        .foregroundStyle(colors.blue)
                }.help(project.file.path)
            }
            if let source = model.items.first(where: { $0.id == project.id }),
               source.audioProjects.first == project, !model.originalUnavailable(source) {
                if project.format != .voiceger {
                    Button { open(.openDefault) } label: {
                        Label(project.format == .musicXML ? "楽譜を開く" : "編集元を開く", systemImage: "arrow.up.right.square")
                    }.foregroundStyle(colors.blue)
                }
                Button { open(.finder) } label: {
                    Label("Finder で表示", systemImage: "folder")
                }.foregroundStyle(colors.blue)
            } else { Text("編集元を確認できません").foregroundStyle(colors.warning) }
            Button {
                if !CreditCopy.put(project.file.path, on: .general) { model.reportFileActionError("パスをコピーできませんでした。") }
            } label: {
                Label("パスをコピー", systemImage: "doc.on.doc")
            }.foregroundStyle(colors.blue)
            if isProject {
                let audio = model.items.filter { $0.id != project.id && $0.audioProjects.first?.id == project.id }
                Text("書き出した音声 · \(audio.count) 件").font(.caption.bold()).foregroundStyle(colors.secondary)
                LazyVStack(alignment: .leading, spacing: 7) {
                    ForEach(audio) { sound in
                        Button { Task { await model.follow(.materials, id: sound.id) } } label: {
                            Label(sound.rowTitle, systemImage: "waveform").foregroundStyle(colors.blue).lineLimit(2)
                        }.help(sound.file.path)
                    }
                }
            }
        }.disabled(model.busy)
    }

    private func open(_ action: FileContextAction) {
        let plan = model.fileOpeningPlan([project.file], library: .materials)
        model.runFileAction(action, plan: plan) {
            model.selected?.id == item.id && model.selected?.audioProjects.first == project &&
                model.items.contains { $0.id == project.id && $0.audioProjects.first == project && !model.originalUnavailable($0) }
        }
    }
}
