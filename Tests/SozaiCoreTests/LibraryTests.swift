import SozaiCore
import Testing

@Test("初回はユーザーのフォルダを勝手に登録しない")
func startsEmpty() {
    let folders = LibraryFolders()
    #expect(folders.paths.isEmpty)
}

@Test("撮影映像の設定で通常の素材や作品の参照先は変わらない")
func independentFolders() {
    var folders = LibraryFolders(paths: [.materials: "/sample/library"])
    folders.paths[.footage] = "/sample/library/takes"
    #expect(folders.paths[.materials] == "/sample/library")
    #expect(folders.paths[.works] == nil)
}
