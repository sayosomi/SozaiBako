import SozaiCore
import SwiftUI

@main
struct SozaiChoApp: App {
    var body: some Scene {
        Window("素材帖", id: "library") {
            FolderSetup()
        }
        .defaultSize(width: 800, height: 540)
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
    @Published var draft = LibraryFolders()
    @Published private(set) var folders = LibraryFolders()
    @Published private(set) var errorMessage: String?
    @Published private(set) var results: [Library: ScanResult] = [:]
    @Published private(set) var busy = false
    private(set) var catalog: Catalog?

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
            errorMessage = nil
        } catch FolderError.duplicateDirectory {
            errorMessage = "別の種類に設定したフォルダです。種類ごとに別の場所を選んでください。"
        } catch {
            errorMessage = "選択したフォルダを開けませんでした。"
        }
    }

    func apply() async {
        guard let catalog, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await catalog.save(draft)
            folders = draft
            results = [:]
            errorMessage = nil
            for library in Library.allCases where folders.paths[library] != nil {
                results[library] = try await catalog.scan(library)
            }
        } catch {
            errorMessage = "登録または読み込みに失敗しました。保存先とフォルダの状態を確認してください。"
        }
    }
}

struct FolderSetup: View {
    @StateObject private var model = LibraryModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("素材のある場所").font(.largeTitle.bold())
            Text("原本は移動しません。素材の中に撮影映像がある場合は、両方を選んでから登録してください。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Library.allCases, id: \.self) { library in
                    folderRow(library)
                    if library != .works { Divider() }
                }
            }
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            if let message = model.errorMessage {
                Text(message).foregroundStyle(.red)
            }
            HStack {
                if model.busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(model.folders == model.draft ? "すべて再読み込み" : "登録して読み込む") {
                    Task { await model.apply() }
                }
                .disabled(model.draft.paths.isEmpty || model.catalog == nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(32)
        .frame(minWidth: 620, idealWidth: 760, maxWidth: 830, minHeight: 460)
        .disabled(model.busy)
        .task { await model.open() }
    }

    private func folderRow(_ library: Library) -> some View {
        HStack(spacing: 14) {
            Image(systemName: library.icon).font(.title2).frame(width: 30)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(library.title).font(.headline)
                    Text(status(library)).foregroundStyle(.secondary).font(.callout)
                }
                Text(model.draft.paths[library] ?? "未設定")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Button("選択…") { model.choose(library) }
                .accessibilityLabel(library.title + "のフォルダを選択")
        }
        .padding(16)
    }

    private func status(_ library: Library) -> String {
        if model.draft != model.folders { return "" }
        guard let result = model.results[library] else { return "" }
        switch result.state {
        case .ready: return "\(result.items.count) 件"
        case .unconfigured: return ""
        case .unavailable: return "未接続または場所が不明（台帳 \(result.items.count) 件）"
        case .unreadable: return "読み取り不可（台帳 \(result.items.count) 件）"
        }
    }
}
