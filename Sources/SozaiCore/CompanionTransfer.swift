import Foundation

/// 走査時の台帳判断。絞り込みで隠れた本体や一時的に不在の本体の判断も保持する。
/// ドラッグ開始は AppKit の同期イベントなので、台帳接続を渡さず局所走査を行う。
public struct CompanionTransferContext: Sendable {
    let folders: LibraryFolders
    private let records: [String: Record]

    private struct Record: Sendable {
        let id: Int64
        let library: Library
        let companions: [CompanionRelation]
    }

    init(folders: LibraryFolders, known: [Asset], current: Set<Int64>) {
        self.folders = folders
        // SQLite では異なる濁点表記が Swift では同じキーになる。重複時は今回の
        // 走査で原本と照合できた ID のみ使い、一意に決まらないときは付属を渡さない。
        records = Dictionary(grouping: known, by: { $0.file.path }).compactMapValues { matches in
            let candidates = matches.count == 1 ? matches : matches.filter { current.contains($0.id) }
            guard candidates.count == 1, let asset = candidates.first else { return nil }
            return Record(id: asset.id, library: asset.library, companions: asset.companions)
        }
    }

    func current(_ asset: Asset) -> [CompanionRelation]? {
        guard let policy = CompanionPolicy(library: asset.library), policy.acceptsBody(asset.file) else { return nil }
        return policy.currentRelations(for: asset, folders: folders) { file in
            records[file.path].map { ($0.id, $0.library.rawValue, $0.companions) }
        }
    }
}

/// 表示順の選択から本体・付属の内訳を一度だけ組み立てる。
public struct TransferPlan: Equatable, Sendable {
    public let bodies: [URL]
    public let files: [URL]
    public let issues: [String]
    public var hasCompanions: Bool { files.count > bodies.count }
    public var canInclude: Bool { hasCompanions && issues.isEmpty }

    public init(targets: [Asset], original: (Asset) -> URL) {
        var bodyList: [URL] = [], all: [URL] = [], problems: [String] = []
        var bodyPaths = Set<String>(), paths = Set<String>()
        for asset in targets {
            let body = original(asset)
            if bodyPaths.insert(body.path).inserted { bodyList.append(body) }
            if paths.insert(body.path).inserted { all.append(body) }
            for relation in asset.transferRelations(for: body) {
                if relation.needsReview {
                    let detail: String
                    if relation.role == .drt, let recorded = asset.workFileGroup(for: body)?.recordedDRT {
                        detail = "登録済み： " + recorded.lastPathComponent
                    } else if case .selected(let file) = relation.choice, !relation.candidates.contains(file) {
                        detail = "指定したファイルなし： " + file.lastPathComponent
                    } else {
                        detail = relation.candidates.map(\.lastPathComponent).joined(separator: "、")
                    }
                    problems.append("\(body.lastPathComponent) · \(relation.role.label)：要確認 " + detail)
                } else if let file = relation.file, paths.insert(file.path).inserted {
                    all.append(file)
                }
            }
        }
        bodies = bodyList
        files = all
        issues = problems
    }

    /// 表示した組と現在の全候補・確定判断が一致しなければ全件保留。
    /// 付属なしで表示された本体も、新しい候補の出現を見逃さない。
    public func validationIssues(targets: [Asset], context: CompanionTransferContext?,
                                 folders: LibraryFolders, workContext: WorkTransferContext? = nil, original: (Asset) -> URL) -> [String] {
        guard canInclude, self == TransferPlan(targets: targets, original: original) else {
            return issues.isEmpty ? ["選択または対象が変わりました。"] : issues
        }
        var problems = files.filter { !OriginalFiles.readable($0) }.map { "読み取れない原本： " + $0.lastPathComponent }
        for asset in targets {
            if asset.library == .works {
                let body = original(asset)
                guard let workContext, workContext.folders == folders,
                      let shown = asset.workFileGroup(for: body),
                      shown == workContext.current(body), !shown.relation.needsReview else {
                    problems.append(body.lastPathComponent + " · DRT：関連を照合できません。")
                    continue
                }
                continue
            }
            if asset.library == .footage, MediaType(asset.file) == .image {
                if folders.ownerRoot(of: asset.file.path) != .photos || !asset.companionInventoryReady ||
                    !OriginalFiles.readableCanonical(asset.file) {
                    problems.append(asset.file.lastPathComponent + "：写真原本を確認できません。")
                }
                continue
            }
            guard let policy = CompanionPolicy(library: asset.library), policy.acceptsBody(asset.file) else { continue }
            guard let context, context.folders == folders, let current = context.current(asset) else {
                problems.append(asset.file.lastPathComponent + "：関連を照合できません。")
                continue
            }
            for relation in current where !asset.companions.contains(relation) {
                problems.append(asset.file.lastPathComponent + " · " + relation.role.label + "：関連が変わりました。")
            }
            if current.count != asset.companions.count {
                problems.append(asset.file.lastPathComponent + "：関連が変わりました。")
            }
        }
        return problems
    }

    public func verifiedFiles(targets: [Asset], context: CompanionTransferContext?,
                              folders: LibraryFolders, workContext: WorkTransferContext? = nil, original: (Asset) -> URL) -> [URL] {
        validationIssues(targets: targets, context: context, folders: folders, workContext: workContext, original: original).isEmpty ? files : []
    }

    /// 確定済みの付属単体。別の選択、候補、消失・変化した対応は対象にしない。
    public static func verifiedCompanion(asset: Asset, role: CompanionRole, file: URL,
                                          context: CompanionTransferContext?, folders: LibraryFolders) -> [URL] {
        guard let context, context.folders == folders,
              let shown = asset.companions.first(where: { $0.role == role }),
              !shown.needsReview, shown.file == file, OriginalFiles.readable(file),
              context.current(asset)?.first(where: { $0.role == role }) == shown else { return [] }
        return [file]
    }
    public static func verifiedWorkDRT(asset: Asset, video: URL, file: URL,
                                       context: WorkTransferContext?, folders: LibraryFolders) -> [URL] {
        guard let context, context.folders == folders, let shown = asset.workFileGroup(for: video),
              !shown.relation.needsReview, shown.relation.file == file,
              context.current(video) == shown else { return [] }
        return [file]
    }

}
