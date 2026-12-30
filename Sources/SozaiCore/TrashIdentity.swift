import Darwin
import Foundation

struct TrashObjectIdentity: Codable, Equatable, Hashable, Sendable {
    let device: Int64
    let inode: UInt64
    let generation: UInt32
    let birthSeconds: Int64
    let birthNanos: Int64

    init(_ value: stat) {
        device = Int64(value.st_dev)
        inode = UInt64(value.st_ino)
        generation = value.st_gen
        birthSeconds = Int64(value.st_birthtimespec.tv_sec)
        birthNanos = Int64(value.st_birthtimespec.tv_nsec)
    }
}

/// 元のファイルとゴミ箱内の実体を識別するための証拠。親階層は名前だけでなく実体も記録する。
public struct TrashFileIdentity: Codable, Equatable, Sendable {
    public let file: URL
    let object: TrashObjectIdentity
    let volumeUUID: String?
    private let bytes: Int64
    private let modifiedSeconds: Int64
    private let modifiedNanos: Int64
    private let changedSeconds: Int64
    private let changedNanos: Int64
    private let links: UInt64
    private let parents: [TrashObjectIdentity]

    public static func read(_ file: URL, requireWritableParent: Bool = false) throws -> Self {
        let parents = try parentIdentities(file)
        let path = file.path
        let attributes = try metadata(path)
        guard attributes.st_mode & S_IFMT == S_IFREG else { throw TrashIdentityError.notRegular }
        guard attributes.st_nlink == 1 else { throw TrashIdentityError.sharedLink }
        let values = try URL(fileURLWithPath: path, isDirectory: false).resourceValues(forKeys: [.canonicalPathKey, .volumeUUIDStringKey])
        guard (values.canonicalPath ?? file.resolvingSymlinksInPath().standardizedFileURL.path) == path
        else { throw TrashIdentityError.changedPath }
        guard access(path, R_OK) == 0 else { throw TrashIdentityError.inaccessible }
        if requireWritableParent {
            guard access(file.deletingLastPathComponent().path, W_OK | X_OK) == 0 else {
                throw TrashIdentityError.inaccessible
            }
        }
        // 読み取り中の祖先や原本の置き換えも判定不能として扱う。
        let result = Self(file: URL(fileURLWithPath: path), attributes: attributes, parents: parents, volumeUUID: values.volumeUUIDString)
        let rechecked = Self(file: result.file, attributes: try metadata(path), parents: try parentIdentities(file),
                             volumeUUID: try URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
        guard result == rechecked else { throw TrashIdentityError.changedPath }
        return result
    }

    private init(file: URL, attributes value: stat, parents: [TrashObjectIdentity], volumeUUID: String?) {
        self.file = file
        object = TrashObjectIdentity(value)
        self.volumeUUID = volumeUUID
        bytes = value.st_size
        modifiedSeconds = Int64(value.st_mtimespec.tv_sec)
        modifiedNanos = Int64(value.st_mtimespec.tv_nsec)
        changedSeconds = Int64(value.st_ctimespec.tv_sec)
        changedNanos = Int64(value.st_ctimespec.tv_nsec)
        links = UInt64(value.st_nlink)
        self.parents = parents
    }

    private static func metadata(_ path: String) throws -> stat {
        var value = stat()
        guard lstat(path, &value) == 0 else {
            throw errno == ENOENT || errno == ENOTDIR ? TrashIdentityError.missing : TrashIdentityError.inaccessible
        }
        return value
    }

    private static func parentIdentities(_ file: URL) throws -> [TrashObjectIdentity] {
        let path = file.path
        let components = path.split(separator: "/")
        // Foundation の standardizedFileURL は /private/var や /private/tmp を別名へ短縮する。
        // 文字列の正規性は自分で確認し、リンクは下の lstat で拒否する。
        guard file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost",
              !file.hasDirectoryPath, file.query == nil, file.fragment == nil, path.hasPrefix("/"), path != "/",
              "/" + components.joined(separator: "/") == path,
              !components.contains("."), !components.contains(".."), !path.contains("\0") else { throw TrashIdentityError.changedPath }
        var ancestor = file.deletingLastPathComponent(), result = [TrashObjectIdentity]()
        while true {
            let value = try metadata(ancestor.path)
            // lstat なのでリンクそのものをディレクトリと認めない。
            guard value.st_mode & S_IFMT == S_IFDIR else { throw TrashIdentityError.changedPath }
            guard access(ancestor.path, X_OK) == 0 else { throw TrashIdentityError.inaccessible }
            result.append(TrashObjectIdentity(value))
            if ancestor.path == "/" { return result }
            let parent = ancestor.deletingLastPathComponent()
            guard parent.path != ancestor.path else { throw TrashIdentityError.changedPath }
            ancestor = parent
        }
    }

    /// ゴミ箱へ移動したときに ctime と親は変わり得る。実体・内容の印を照合する。
    public func sameOriginal(as other: Self) -> Bool {
        object == other.object && bytes == other.bytes && modifiedSeconds == other.modifiedSeconds
            && modifiedNanos == other.modifiedNanos && links == other.links
    }

    /// 再起動・再接続では st_dev は変わる。永続記録ではボリュームの UUID を必須とする。
    /// 現在の操作の照合 (sameOriginal/matchesCurrent) は従来どおり厳密な実体・親の確認。
    func samePersistedOriginal(as other: Self) -> Bool {
        guard let volumeUUID, !volumeUUID.isEmpty, volumeUUID == other.volumeUUID else { return false }
        return object.inode == other.object.inode && object.generation == other.object.generation
            && object.birthSeconds == other.object.birthSeconds && object.birthNanos == other.object.birthNanos
            && bytes == other.bytes && modifiedSeconds == other.modifiedSeconds
            && modifiedNanos == other.modifiedNanos && links == other.links
    }

    public func matchesCurrent(requireWritableParent: Bool = false) -> Bool {
        (try? Self.read(file, requireWritableParent: requireWritableParent)) == self
    }

    public func parentsMatch() -> Bool {
        (try? Self.parentIdentities(file)) == parents
    }

    /// 帰属の確認にだけ使用する。台帳上の古いパスがリンクを経由して
    /// 現在の原本を参照していても見落とさない。移動先の構築には使わない。
    static func referencedObject(_ file: URL) -> TrashReferenceIdentity {
        guard file.isFileURL else { return .missing }
        guard file.host == nil || file.host == "" || file.host == "localhost",
              file.path.hasPrefix("/"), !file.path.contains("\0") else { return .uncertain }
        var value = stat()
        if stat(file.path, &value) == 0 { return .present(TrashObjectIdentity(value)) }
        // 確実な消失と、権限等で照合できない場合を区別する。
        return errno == ENOENT || errno == ENOTDIR ? .missing : .uncertain
    }

    static func missing(_ file: URL) -> Bool {
        var value = stat()
        return lstat(file.path, &value) != 0 && errno == ENOENT
    }
}

enum TrashIdentityError: Error, LocalizedError {
    case missing, notRegular, changedPath, inaccessible, sharedLink

    var errorDescription: String? {
        switch self {
        case .missing: "原本または保管先が見つかりません。"
        case .notRegular: "通常ファイルではありません。"
        case .changedPath: "保存場所またはリンクを確認できません。"
        case .inaccessible: "原本または保管先にアクセスできません。"
        case .sharedLink: "原本がハードリンクで共有されています。"
        }
    }
}

enum TrashReferenceIdentity {
    case present(TrashObjectIdentity)
    case missing
    case uncertain
}
