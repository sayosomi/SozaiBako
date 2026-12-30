import Foundation

public enum FileContextAction: String, CaseIterable, Sendable {
    case finder = "Finder で表示"
    case openDefault = "デフォルトのアプリで開く"
    case openWith = "このアプリケーションで開く…"
    case details = "詳細を表示"
    case editInfo = "情報を編集…"
    case editCompanions = "付属ファイルの関連を編集…"
    case copySpeech = "セリフをコピー"
    case trash = "ゴミ箱に入れる…"
    case createGroup = "素材をグループ化…"
    case addToGroup = "既存のグループに追加…"
    case manageGroup = "素材グループを編集…"
    case removeFromGroup = "選択した素材をグループから外す"
    case dissolveGroup = "素材グループを解除"
    case editTags = "タグを編集…"

    public static let fileActions: [Self] = [.finder, .openDefault, .openWith]
}

/// 右クリックと選択欄の操作はドラッグと同じ表示中の対象を使う。版は確認時の ID と URL を保持。
public struct BodyFileContext: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let asset: Int64
        public let version: Int64?
        public let file: URL
    }
    public let library: Library
    public let row: Int64?
    public let entries: [Entry]
    public let actions: [FileContextAction]
    public let rowIDs: [Int64]
    public let materialGroupClaims: MaterialGroupClaims?

    public init?(library: Library, row: Int64? = nil, selection: AssetSelection,
                 visible: [Asset], activeVersions: [Int64: Int64] = [:], projection: MaterialGroupProjection? = nil) {
        let clicked = row.flatMap { id in visible.first { $0.id == id } }
        guard row == nil || clicked != nil else { return nil }
        let rows = selection.targets(from: clicked, in: visible)
        let targets = selection.operationTargets(from: clicked, in: visible, projection: projection)
        guard !targets.isEmpty, targets.allSatisfy({ $0.library == library }) else { return nil }
        self.library = library
        self.row = row
        rowIDs = rows.map(\.id)
        materialGroupClaims = projection?.claims(for: rows)
        entries = targets.map { item in
            let version = item.activeVersion(preferred: activeVersions[item.id])
            return Entry(asset: item.id, version: version?.id, file: version?.video ?? item.file)
        }
        var commands = FileContextAction.fileActions + [.details]
        let collapsed = rows.contains { projection?.collapsed[$0.id] != nil }
        if targets.count == 1, !collapsed, let item = targets.first {
            commands.append(.editInfo)
            if (library != .works && !item.companions.isEmpty)
                || (library == .works && item.work != nil && entries.first?.version != nil) {
                commands.append(.editCompanions)
            }
            if library == .materials, item.speech.body?.isEmpty == false { commands.append(.copySpeech) }
        }
        if library != .works, !commands.contains(.editInfo) { commands.append(.editInfo) }
        if let projection, library == .materials {
            commands.append(.editTags)
            if projection.canCreate(rows) { commands.append(.createGroup) }
            if !projection.addDestinations(rows).isEmpty { commands.append(.addToGroup) }
            let memberGroups = rows.compactMap { projection.memberships[$0.id] }
            if memberGroups.count == rows.count, Set(memberGroups.map { $0.record.id }).count == 1,
               let group = memberGroups.first {
                commands.append(.manageGroup)
                if projection.expanded.contains(group.record.id), !collapsed {
                    commands.append(.removeFromGroup)
                }
                commands.append(.dissolveGroup)
            }
        }
        commands.append(.trash)
        actions = commands
    }

    /// 明示した単体の詳細・関連編集だけ通常選択へ切り替える。一括操作やメニュー取消では変更しない。
    /// 行の再生操作は経由せず、確定した対象を選んでからモードを変えるため別の表示行に移らない。
    public func adoptedSelection(for action: FileContextAction, selection: AssetSelection,
                                 visible: [Asset], activeVersions: [Int64: Int64], projection: MaterialGroupProjection? = nil) -> AssetSelection? {
        guard actions.contains(action),
              let targets = currentTargets(library: library, selection: selection,
                                           visible: visible, activeVersions: activeVersions, projection: projection) else { return nil }
        var next = selection
        let rows = rowIDs.compactMap { id in visible.first { $0.id == id } }
        guard rows.count == rowIDs.count else { return nil }
        if rowIDs != selection.items(in: visible).map(\.id) { next.selectGroup(rows) }
        if targets.count == 1 && rows.allSatisfy({ projection?.collapsed[$0.id] == nil }) && (action == .details || action == .editCompanions) {
            next.setMultiple(false, in: visible)
        }
        return next
    }

    public var files: [URL] { entries.map(\.file) }
    public var title: String { entries.count == 1 ? entries[0].file.lastPathComponent : "\(entries.count) 件の本体" }

    /// メニューを開いた時点の一覧・選択・版を再照合。古い行や別の版に切り替わった場合は停止。
    public func currentTargets(library: Library, selection: AssetSelection, visible: [Asset],
                               activeVersions: [Int64: Int64], projection: MaterialGroupProjection? = nil) -> [Asset]? {
        guard self == BodyFileContext(library: library, row: row, selection: selection,
                                      visible: visible, activeVersions: activeVersions, projection: projection) else { return nil }
        let clicked = row.flatMap { id in visible.first { $0.id == id } }
        let targets = selection.operationTargets(from: clicked, in: visible, projection: projection)
        return targets.map(\.id) == entries.map(\.asset) ? targets : nil
    }
}

public enum DetailFileKind: Equatable, Sendable {
    case body
    case confirmed(CompanionRole)
    case candidate(CompanionRole)
    case workAttachment
}

/// 詳細では指定した実ファイルだけを対象にする。候補・共通付属も本体操作へ昇格させない。
public struct DetailFileContext: Equatable, Sendable {
    public let library: Library
    public let asset: Int64
    public let version: Int64?
    public let body: URL
    public let file: URL
    public let kind: DetailFileKind
    public var actions: [FileContextAction] { FileContextAction.fileActions }

    public init?(item: Asset, activeVersion: Int64?, file: URL, kind: DetailFileKind) {
        let version = item.activeVersion(preferred: activeVersion)
        let body = version?.video ?? item.file
        switch kind {
        case .body:
            guard body == file else { return nil }
        case .confirmed(let role):
            let relations = item.transferRelations(for: body)
            guard relations.contains(where: { $0.role == role && $0.file == file && !$0.needsReview }) else { return nil }
        case .candidate(let role):
            let relations = item.transferRelations(for: body)
            guard let relation = relations.first(where: { $0.role == role }), relation.needsReview,
                  relation.awaitingRestore != file,
                  relation.candidates.contains(file) || (role == .drt && item.workFileGroup(for: body)?.recordedDRT == file)
            else { return nil }
        case .workAttachment:
            guard let work = item.work, !item.workTrashPending.contains(file),
                  work.cover == file || work.subtitles.contains(file) || work.related.contains(file) else { return nil }
        }
        self.library = item.library
        self.asset = item.id
        self.version = version?.id
        self.body = body
        self.file = file
        self.kind = kind
    }

    public func matches(item: Asset, activeVersion: Int64?) -> Bool {
        self == DetailFileContext(item: item, activeVersion: activeVersion, file: file, kind: kind)
    }
}
