/// 素材・撮影映像・完成作品はそれぞれ独立した検索対象。
public enum Library: String, CaseIterable, Codable, Sendable {
    case materials
    case footage
    case works
}

/// 初回起動では利用者が選んだフォルダだけを対象にする。
public struct LibraryFolders: Codable, Equatable, Sendable {
    public var paths: [Library: String]

    public init(paths: [Library: String] = [:]) {
        self.paths = paths
    }
}
