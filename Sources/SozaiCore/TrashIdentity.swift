import Darwin
import Foundation

struct TrashObjectIdentity: Codable, Equatable, Hashable, Sendable {
    let device: Int64
    let inode: UInt64
    let generation: UInt32
    let birthSeconds: Int64
    let birthNanos: Int64

    func samePersistedObject(as other: Self) -> Bool {
        inode == other.inode && generation == other.generation &&
        birthSeconds == other.birthSeconds && birthNanos == other.birthNanos
    }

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
    private let parentVolumes: [String?]?

    public static func read(_ file: URL, requireWritableParent: Bool = false) throws -> Self {
        let evidence = try parentEvidence(file)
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
        let result = Self(file: URL(fileURLWithPath: path), attributes: attributes, parents: evidence.objects, volumeUUID: values.volumeUUIDString, parentVolumes: evidence.volumes)
        let recheckedParents = try parentEvidence(file)
        let rechecked = Self(file: result.file, attributes: try metadata(path), parents: recheckedParents.objects,
                             volumeUUID: try URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString,
                             parentVolumes: recheckedParents.volumes)
        guard result == rechecked else { throw TrashIdentityError.changedPath }
        return result
    }

    private init(file: URL, attributes value: stat, parents: [TrashObjectIdentity], volumeUUID: String?, parentVolumes: [String?]?) {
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
        self.parentVolumes = parentVolumes
    }

    private static func metadata(_ path: String) throws -> stat {
        var value = stat()
        guard lstat(path, &value) == 0 else {
            throw errno == ENOENT || errno == ENOTDIR ? TrashIdentityError.missing : TrashIdentityError.inaccessible
        }
        return value
    }

    private static func parentEvidence(_ file: URL) throws -> (objects: [TrashObjectIdentity], volumes: [String?]) {
        let path = file.path
        let components = path.split(separator: "/")
        // Foundation の standardizedFileURL は /private/var や /private/tmp を別名へ短縮する。
        // 文字列の正規性は自分で確認し、リンクは下の lstat で拒否する。
        guard file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost",
              !file.hasDirectoryPath, file.query == nil, file.fragment == nil, path.hasPrefix("/"), path != "/",
              "/" + components.joined(separator: "/") == path,
              !components.contains("."), !components.contains(".."), !path.contains("\0") else { throw TrashIdentityError.changedPath }
        var ancestor = file.deletingLastPathComponent(), result = [TrashObjectIdentity](), volumes = [String?]()
        while true {
            let value = try metadata(ancestor.path)
            // lstat なのでリンクそのものをディレクトリと認めない。
            guard value.st_mode & S_IFMT == S_IFDIR else { throw TrashIdentityError.changedPath }
            guard access(ancestor.path, X_OK) == 0 else { throw TrashIdentityError.inaccessible }
            result.append(TrashObjectIdentity(value))
            volumes.append(try? URL(fileURLWithPath: ancestor.path, isDirectory: true).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString)
            if ancestor.path == "/" { return (result, volumes) }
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
        return object.samePersistedObject(as: other.object)
            && bytes == other.bytes && modifiedSeconds == other.modifiedSeconds
            && modifiedNanos == other.modifiedNanos && links == other.links
    }

    /// ゴミ箱の記録された位置からまだ動かしていない原本には ctime も要求する。
    func samePersistedLocation(as other: Self) -> Bool {
        samePersistedOriginal(as: other) && changedSeconds == other.changedSeconds && changedNanos == other.changedNanos
    }

    public func matchesCurrent(requireWritableParent: Bool = false) -> Bool {
        (try? Self.read(file, requireWritableParent: requireWritableParent)) == self
    }

    public func parentsMatch() -> Bool {
        (try? Self.parentEvidence(file).objects) == parents
    }

    /// 原本の復元はファイルの実体だけでなく、元の保存場所の親階層も一致する必要がある。
    /// 戻したファイルを別の親で古い台帳へ再結合しない。同じ証拠を確認・実行・走査で使う。
    func matchesRestoredOriginal(_ actual: Self) -> Bool {
        guard file.path == actual.file.path, samePersistedOriginal(as: actual) else { return false }
        return persistedParentsMatch(objects: actual.parents, volumes: actual.parentVolumes,
                                     currentFileDevice: actual.object.device)
    }

    /// 再接続ごとに変わる device 番号は比較しない。祖先ごとのボリューム UUID と実体を照合。
    private func persistedParentsMatch(objects: [TrashObjectIdentity], volumes: [String?]?,
                                       currentFileDevice: Int64?) -> Bool {
        guard let volumes, objects.count == parents.count, volumes.count == parents.count else { return false }
        if let parentVolumes {
            guard parentVolumes.count == parents.count else { return false }
            return parents.indices.allSatisfy { index in
                guard let uuid = parentVolumes[index], !uuid.isEmpty, volumes[index] == uuid else { return false }
                return parents[index].samePersistedObject(as: objects[index])
            }
        }
        // v7 以前は祖先個別の UUID がない。原本自身の安定 UUID と当時の device が
        // 一致していた祖先だけを同一ボリュームとして再接続後も照合する。それ以外は旧来の厳密な実体を要求する。
        guard let volumeUUID, !volumeUUID.isEmpty, let currentFileDevice else { return false }
        return parents.indices.allSatisfy { index in
            if parents[index].device == object.device {
                return objects[index].device == currentFileDevice && volumes[index] == volumeUUID
                    && parents[index].samePersistedObject(as: objects[index])
            }
            return parents[index] == objects[index]
        }
    }

    func persistedParentsMatch() -> Bool {
        // アプリで新たな復元を行うのは全祖先の証拠が揃った v8 の受領証だけ。
        guard parentVolumes != nil, let current = try? Self.parentEvidence(file) else { return false }
        return persistedParentsMatch(objects: current.objects, volumes: current.volumes, currentFileDevice: nil)
    }

    /// 確認時の現在の親を固定する。復元先は存在していなくても親だけ照合できる。
    func currentParent() throws -> TrashObjectIdentity {
        guard persistedParentsMatch(), let parent = try Self.parentEvidence(file).objects.first else {
            throw TrashIdentityError.changedPath
        }
        return parent
    }

    func matchesDescriptorStat(_ value: stat) -> Bool {
        value.st_mode & S_IFMT == S_IFREG && value.st_nlink == 1
            && object == TrashObjectIdentity(value) && bytes == value.st_size
            && modifiedSeconds == Int64(value.st_mtimespec.tv_sec) && modifiedNanos == Int64(value.st_mtimespec.tv_nsec)
            && changedSeconds == Int64(value.st_ctimespec.tv_sec) && changedNanos == Int64(value.st_ctimespec.tv_nsec)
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
