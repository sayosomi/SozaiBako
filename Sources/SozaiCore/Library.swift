/// 素材・撮影（映像と写真）・完成作品はそれぞれ独立した検索対象。
public enum Library: String, CaseIterable, Codable, Sendable {
    case materials
    case footage
    case works
}

/// 物理フォルダの所有は画面と区別する。写真と映像は同じ撮影台帳に属する。
public enum FolderRoot: String, CaseIterable, Codable, Sendable {
    case materials, footage, photos, works

    public init(library: Library) {
        switch library {
        case .materials: self = .materials
        case .footage: self = .footage
        case .works: self = .works
        }
    }

    public var library: Library {
        switch self {
        case .materials: .materials
        case .footage, .photos: .footage
        case .works: .works
        }
    }

    public static func of(_ asset: Asset) -> Self {
        asset.library == .footage && asset.media == .image ? .photos : Self(library: asset.library)
    }

    public func accepts(_ type: MediaType, timelines: Bool = false) -> Bool {
        switch self {
        case .materials: type != .other
        case .footage: type == .video
        case .photos: type == .image
        case .works: type == .video || (timelines && type == .timeline)
        }
    }
}

/// 初回起動では利用者が選んだフォルダだけを対象にする。旧JSONのpathsはそのまま保持する。
public struct LibraryFolders: Codable, Equatable, Sendable {
    public var paths: [Library: String]
    public var photoPath: String?

    public init(paths: [Library: String] = [:], photoPath: String? = nil) {
        self.paths = paths
        self.photoPath = photoPath
    }

    public var rootPaths: [FolderRoot: String] {
        var result = Dictionary(uniqueKeysWithValues: paths.map { (FolderRoot(library: $0.key), $0.value) })
        result[.photos] = photoPath
        return result
    }

    public func path(for root: FolderRoot) -> String? {
        root == .photos ? photoPath : paths[root.library]
    }

    public func configured(_ library: Library) -> Bool {
        rootPaths.keys.contains { $0.library == library }
    }
}
