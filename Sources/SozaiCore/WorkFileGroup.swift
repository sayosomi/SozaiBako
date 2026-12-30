import Foundation

/// 版の確定した原本組。作品共通の付属・使用素材・プロジェクトは含まない。
public struct WorkFileGroup: Equatable, Sendable {
    public let version: Int64?
    public let video: URL
    public let recordedDRT: URL?
    public let relation: CompanionRelation
    public var label: String {
        relation.needsReview ? "要確認" : relation.file == nil ? "動画のみ" : "DRT"
    }
}

public extension Asset {
    var availableWorkCover: URL? {
        work?.cover.flatMap { workTrashPending.contains($0) ? nil : $0 }
    }

    func workFileGroup(for video: URL) -> WorkFileGroup? {
        workFileGroups.first { $0.video == video }
    }

    func transferRelations(for body: URL) -> [CompanionRelation] {
        library == .works ? workFileGroup(for: body).map { [$0.relation] } ?? [] : companions
    }
    /// 現在選んだ版に対応する関連だけ。未確定候補も区別できる。
    func relatedCompanions(preferredVersion: Int64? = nil) -> [CompanionRelation] {
        let body = activeVersion(preferred: preferredVersion)?.video ?? file
        return transferRelations(for: body).filter { $0.role.available(in: library) }
    }

    func confirmedCompanions(preferredVersion: Int64? = nil) -> [CompanionRelation] {
        relatedCompanions(preferredVersion: preferredVersion).filter { !$0.needsReview && $0.file != nil }
    }

}

/// 台帳の書き出し受領証を用い、現在も同じ組かを確認する。新規の推定組は移動・受け渡しに使わない。
public struct WorkTransferContext: Sendable {
    let folders: LibraryFolders
    private let versions: [String: Record]
    private let pending: Set<String>
    private struct Record: Sendable {
        let id: Int64
        let drt: URL?
        let pair: ExportPair?
        let excluded: Bool
    }

    init(folders: LibraryFolders, versions: [WorkVersion], records: [Int64: String], pending: Set<String> = []) throws {
        self.folders = folders
        self.pending = pending
        self.versions = try Dictionary(uniqueKeysWithValues: versions.map { version in
            let record = records[version.id]
            let pair = try ExportPair.decode(record)
            return (version.video.path, Record(id: version.id, drt: version.drt, pair: pair, excluded: record == "" && version.drt == nil))
        })
    }

    private func safeOriginal(_ file: URL) -> Bool {
        guard !pending.contains(file.path), OriginalFiles.readable(file),
              let values = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.canonicalPathKey]),
              (values.canonicalPath ?? file.resolvingSymlinksInPath().standardizedFileURL.path) == file.path
        else { return false }
        let owner = folders.owner(of: file.path)
        return owner == nil || owner == .works
    }

    func group(for video: URL, candidates: ExportCandidates?, inventoryReady: Bool) -> WorkFileGroup {
        let record = versions[video.path]
        let timeline = record?.drt
        let choice: CompanionChoice = record?.excluded == true ? .excluded :
            (record?.pair?.manual == true ? timeline.map(CompanionChoice.selected) ?? .automatic : .automatic)
        let options = candidates?.timelines ?? []
        var confirmed: URL?
        var review = !inventoryReady || !safeOriginal(video)
        if let timeline {
            // 旧対応を保持しても、片側再出力・欠落・競合で再確定するまでは渡さない。
            if let pair = record?.pair, pair.video.path == video.path, pair.timeline.path == timeline.path,
               pair.unchanged(), safeOriginal(timeline),
               (pair.manual == true || candidates?.unique(video, timeline) == true), !review,
               !versions.values.contains(where: { $0.id != record?.id && $0.drt == timeline }) {
                confirmed = timeline
            } else { review = true }
        } else if record?.excluded != true && !options.isEmpty {
            review = true
        }
        return WorkFileGroup(version: record?.id, video: video, recordedDRT: timeline,
            relation: CompanionRelation(role: .drt, choice: choice, candidates: options, file: confirmed, needsReview: review,
                                        awaitingRestore: timeline.flatMap { pending.contains($0.path) ? $0 : nil }))
    }

    func current(_ video: URL) -> WorkFileGroup {
        if folders.owner(of: video.path) == .works {
            let inventory = Inventory.readSiblings(of: video, in: .works, folders: folders, timelines: true)
            return group(for: video, candidates: ExportCandidates.grouped(inventory.files)[ExportCandidates.key(video)],
                         inventoryReady: inventory.state == .ready && inventory.files.contains(video))
        }
        // 管理外の手動指定は同名自動検出の対象外。記録した組だけを見る。
        return group(for: video, candidates: nil, inventoryReady: folders.owner(of: video.path) == nil)
    }
}
