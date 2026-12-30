import SozaiCore
import SwiftUI

@main
struct SozaiChoApp: App {
    @StateObject private var keys = KeyController()
    private let restoreFailed: Bool

    init() {
        do {
            try Catalog.activateRestore(at: .standard, defaults: .standard)
            restoreFailed = false
        } catch { restoreFailed = true }
    }

    var body: some Scene {
        Window("SozaiBako", id: "library") {
            if restoreFailed {
                Text("復元用コピーを開けません。SozaiBakoを終了し、保管した SozaiCho フォルダに戻してください。")
                    .padding(32)
            } else {
                LibraryView(keys: keys)
            }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1080, height: 706)
        .commands { ShortcutMenu(keys: keys) }
    }
}
