import Foundation

/// 画面で選んだ本体の台帳 ID。任意のパスや付属単体を移動対象にできない。
public enum TrashTarget: Hashable, Sendable {
    case asset(Library, Int64)
    case version(work: Int64, version: Int64)
    case work(Int64)
    case candidate(Int64)
}

public enum TrashRole: String, Codable, Hashable, Sendable {
    case body = "本体", txt = "TXT", lab = "LAB", xml = "XML", drt = "DRT"
    case cover = "サムネイル", subtitle = "字幕", related = "関連ファイル"

    init(_ role: CompanionRole) {
        self = switch role {
        case .txt: .txt
        case .lab: .lab
        case .xml: .xml
        case .drt: .drt
        }
    }
}

public struct TrashEntry: Equatable, Sendable {
    public let file: URL
    public let role: TrashRole
}

public struct TrashGroup: Equatable, Sendable {
    public let target: TrashTarget
    public let title: String
    public let entries: [TrashEntry]
    // 確定済みファイルだけでなく、判断・候補の変化も確認時と比較する。
    let relations: [CompanionRelation]
    let workGroup: WorkFileGroup?
}

public struct TrashIssue: Equatable, Sendable {
    public let file: URL?
    public let message: String

    init(_ file: URL?, _ message: String) {
        self.file = file
        self.message = message
    }
}

public struct TrashUsageWarning: Equatable, Sendable {
    public let work: Int64
    public let version: Int64
    public let title: String
    public let versionName: String
    public let files: [URL]
}

public struct TrashSharing: Equatable, Sendable {
    public let file: URL
    public let owners: [String]
    public let includesUnselected: Bool
}

public struct TrashPlan: Equatable, Sendable {
    let authority: UUID
    let folders: LibraryFolders
    public let targets: [TrashTarget]
    public let groups: [TrashGroup]
    public let files: [URL]
    public let issues: [TrashIssue]
    public let usage: [TrashUsageWarning]
    public let sharing: [TrashSharing]
    let identities: [TrashFileIdentity]
    let neighborhoods: [TrashNeighborhood]
    let materialGroupClaims: MaterialGroupClaims?

    public var canExecute: Bool { !files.isEmpty && files.count == identities.count && issues.isEmpty }
    public var fileCount: Int { files.count }
    public func isOutsideManagedFolders(_ file: URL) -> Bool { folders.owner(of: file.path) == nil }
}

/// 実際に移動された通常ファイルに限る。後続の復元処理は両方の同一性を照合できる。
public struct TrashReceipt: Codable, Equatable, Sendable {
    public let original: TrashFileIdentity
    public let destination: TrashFileIdentity
}

public enum TrashFileStatus: Equatable, Sendable {
    case moved(TrashReceipt)
    case failed(message: String, reportedDestination: URL?)
    case unprocessed
}

public struct TrashFileResult: Equatable, Sendable {
    public let file: URL
    public let status: TrashFileStatus
}

public struct TrashResult: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable { case cancelled, blocked, completed, failed }
    public let outcome: Outcome
    public let files: [TrashFileResult]
    public let issues: [TrashIssue]
    public internal(set) var recordingFailed = false

    public var moved: [TrashReceipt] {
        files.compactMap { if case .moved(let receipt) = $0.status { receipt } else { nil } }
    }
    public var needsRescan: Bool { outcome == .completed || outcome == .failed }
}
