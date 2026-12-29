import SozaiCore
import SwiftUI

@main
struct SozaiChoApp: App {
    var body: some Scene {
        Window("素材帖", id: "library") {
            LibraryView()
        }
        .defaultSize(width: 900, height: 580)
    }
}

@MainActor
final class LibraryModel: ObservableObject {
    @Published private(set) var folders = LibraryFolders()
    @Published private(set) var errorMessage: String?
    private(set) var catalog: Catalog?

    func open() async {
        guard catalog == nil else { return }
        do {
            let database = try Catalog()
            folders = try await database.folders()
            catalog = database
            errorMessage = nil
        } catch {
            errorMessage = "台帳またはフォルダ設定を読み込めませんでした。保存先を確認してください。"
        }
    }
}

private struct LibraryView: View {
    @StateObject private var model = LibraryModel()

    var body: some View {
        ContentUnavailableView {
            Label("素材帖", systemImage: "square.3.layers.3d")
        } description: {
            if let error = model.errorMessage {
                Text(error)
            } else if model.folders.paths.isEmpty {
                Text("まだフォルダが登録されていません")
            } else {
                Text("登録済みのフォルダは \(model.folders.paths.count) 件です")
            }
        }
        .frame(minWidth: 480, minHeight: 320)
        .task { await model.open() }
    }
}
