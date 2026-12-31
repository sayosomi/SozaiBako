import Foundation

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
    private var additionalMaterials: [String]?
    private var rules: [String: MaterialRules]?

    public var materialPaths: [String] { [paths[.materials]].compactMap { $0 } + (additionalMaterials ?? []) }
    var allPaths: [String] { Array(rootPaths.values) + (additionalMaterials ?? []) }

    public subscript(material path: String) -> MaterialRules {
        get { rules?[path] ?? MaterialRules() }
        set {
            guard materialPaths.contains(path) else { return }
            var next = rules ?? [:]
            next[path] = newValue == MaterialRules() ? nil : newValue
            rules = next.isEmpty ? nil : next
        }
    }

    public var hasFolderTags: Bool {
        rules?.values.contains { $0.tagFirstFolder || !$0.commonTags.isEmpty } == true
    }

    public func displayName(for path: String) -> String {
        let name = self[material: path].name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? (path as NSString).lastPathComponent : name
    }

    mutating func setMaterialPaths(_ list: [String]) {
        paths[.materials] = list.first
        additionalMaterials = list.count > 1 ? Array(list.dropFirst()) : nil
        rules = rules?.filter { list.contains($0.key) }
        if rules?.isEmpty == true { rules = nil }
    }

    public mutating func setDestination(_ path: String) {
        guard materialPaths.contains(path) else { return }
        setMaterialPaths([path] + materialPaths.filter { $0 != path })
    }

    public mutating func removeMaterial(_ path: String) {
        setMaterialPaths(materialPaths.filter { $0 != path })
    }

    func validate() throws {
        let all = allPaths
        guard Set(all).count == all.count else { throw FolderError.duplicateDirectory }
        guard materialPaths.allSatisfy({ TagText.input(self[material: $0].commonTags) != nil })
        else { throw FilenameTagError.invalidTags }
    }

    public init(paths: [Library: String] = [:], photoPath: String? = nil) {
        self.paths = paths
        self.photoPath = photoPath
    }

    /// 旧設定に対応する各用途の代表パス。素材すべての列挙には materialPaths を使う。
    public var rootPaths: [FolderRoot: String] {
        var result = Dictionary(uniqueKeysWithValues: paths.map { (FolderRoot(library: $0.key), $0.value) })
        result[.photos] = photoPath
        return result
    }

    public func path(for root: FolderRoot) -> String? {
        root == .photos ? photoPath : paths[root.library]
    }

    /// 設定の入れ子は最も深い場所が所有する。切断中でも同じ判定を使う。
    public func location(of path: String) -> (root: FolderRoot, path: String)? {
        var best: (FolderRoot, String)?, length = -1
        func consider(_ type: FolderRoot, _ root: String) {
            guard path == root || path.hasPrefix(root == "/" ? root : root + "/") else { return }
            if root.count > length { best = (type, root); length = root.count }
            else if root.count == length { best = nil }
        }
        for (library, root) in paths { consider(FolderRoot(library: library), root) }
        if let photoPath { consider(.photos, photoPath) }
        for root in additionalMaterials ?? [] { consider(.materials, root) }
        return best
    }

    func includes(_ file: URL) -> Bool {
        guard let location = location(of: file.path) else { return false }
        return location.root != .materials || self[material: location.path].includes(file, in: location.path)
    }

    public func configured(_ library: Library) -> Bool {
        rootPaths.keys.contains { $0.library == library }
    }
}

/// 表示名やコピー先を変えても、場所の識別にはディスク上の正規パスを使う。
public struct MaterialRules: Codable, Equatable, Sendable {
    public var name = ""
    public var commonTags = ""
    public var tagFirstFolder = false
    public var useFilenameRules = true
    public var extensions = ""
    public var exclusions = ""

    public init() {}

    private func tokens(_ text: String) -> [String] {
        text.split { $0.isWhitespace || ",、，".contains($0) }.map { $0.lowercased() }
    }

    func excludesDirectory(_ name: String) -> Bool {
        !exclusions.isEmpty && tokens(exclusions).contains(name.lowercased())
    }

    func includes(_ file: URL, in root: String) -> Bool {
        if !extensions.isEmpty {
            let allowed = tokens(extensions)
            let ext = file.pathExtension.lowercased()
            guard allowed.isEmpty || allowed.contains(ext) || allowed.contains("." + ext) else { return false }
        }
        guard !exclusions.isEmpty else { return true }
        let parts = file.path.dropFirst(root.count).lowercased().split(separator: "/")
        return !tokens(exclusions).contains { word in
            if word.hasPrefix("*.") { return file.lastPathComponent.lowercased().hasSuffix(word.dropFirst()) }
            return parts.contains(Substring(word))
        }
    }

    func tags(for file: URL, in root: String) -> [String] {
        var tags = TagText.input(commonTags) ?? []
        if tagFirstFolder {
            let parts = file.path.dropFirst(root.count).split(separator: "/")
            if parts.count > 1 {
                let name = String(parts[0])
                if TagText.stored(name) == [name], !TagText.contains(tags, equivalentTo: name) { tags.append(name) }
            }
        }
        return tags
    }
}
