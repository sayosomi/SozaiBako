import SozaiCore
import SwiftUI

@main
struct SozaiChoApp: App {
    private let folders = LibraryFolders()

    var body: some Scene {
        Window("素材帖", id: "library") {
            LibraryView(folders: folders)
        }
        .defaultSize(width: 900, height: 580)
    }
}

private struct LibraryView: View {
    let folders: LibraryFolders

    var body: some View {
        ContentUnavailableView {
            Label("素材帖", systemImage: "square.3.layers.3d")
        } description: {
            if folders.paths.isEmpty {
                Text("まだフォルダが登録されていません")
            }
        }
        .frame(minWidth: 480, minHeight: 320)
    }
}
