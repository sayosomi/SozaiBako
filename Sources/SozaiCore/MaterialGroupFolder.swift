import Darwin
import Foundation
import SQLite3

public enum GroupFolderError: Error, LocalizedError {
    case name, scope, changed, conflict, alreadyTogether, incomplete, unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .name: "フォルダ名に使えるグループ名を入力してください。先頭のピリオドや / と : は使えません。"
        case .scope: "同じ素材フォルダ内の、読み取り可能な原本を選んでください。移動先が除外対象の場合も移動できません。"
        case .changed: "所属、原本、付属または保存場所が変わりました。一覧を再読み込みして確認してください。"
        case .conflict: "同名のフォルダ、ファイルまたは台帳の記録があります。上書きせずに中止しました。"
        case .alreadyTogether: "すべての原本がすでにこのフォルダにあります。"
        case .incomplete: "作成したコピーの一部を取り消せませんでした。元の場所と移動先を確認してください。"
        case .unavailable(let reason): reason
        }
    }
}

/// 画面で確認した所属と原本を固定する。絞り込み時も保存する組の全員を対象にする。
public struct MaterialGroupFolderPlan: Equatable, Sendable {
    public let directory: URL
    public let group: MaterialGroup
    let existing: MaterialGroup?
    let originals: TrashPlan
    let createDirectory: Bool

    public var sources: [URL] { originals.files.filter { $0.deletingLastPathComponent().path != directory.path } }
    public var usedInWorks: Int { originals.usage.count }

    func destination(_ file: URL) -> URL {
        directory.appendingPathComponent(file.lastPathComponent, isDirectory: false)
    }
}

extension Catalog {
    public func prepareGroupFolder(_ assets: [Asset], representative: Int64, name: String,
                                   existing: MaterialGroup? = nil) throws -> MaterialGroupFolderPlan {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              name.rangeOfCharacter(from: .controlCharacters) == nil else { throw GroupFolderError.name }
        let group = MaterialGroup(id: existing?.id ?? UUID(), name: name,
                                  representative: representative, members: assets.map(\.id))
        try db.execute("BEGIN")
        defer { try? db.execute("ROLLBACK") }
        let plan = try groupFolderPlan(group, existing: existing)
        guard zip(assets, plan.originals.groups).allSatisfy({ asset, source in
            asset.library == .materials && asset.file == source.entries.first?.file && asset.companions == source.relations
        }) else { throw GroupFolderError.changed }
        return plan
    }

    private func groupFolderPlan(_ group: MaterialGroup, existing: MaterialGroup?) throws -> MaterialGroupFolderPlan {
        let records = try materialGroups()
        guard records.first(where: { $0.id == group.id }) == existing, group.members.count >= 2,
              group.members.contains(group.representative) else { throw GroupFolderError.changed }
        try validateNewMembers(group.members, existing: existing, records: records)
        let claims = MaterialGroupClaims(ids: Set(group.members), records: existing.map { [$0] } ?? [], hidden: [])
        try verifyMaterialGroupClaims(claims)
        // 原本・付属の確定、復元待ち、他作品との共有、親ディレクトリの照合を移動処理で共用する。
        var references = Set<TrashOwnershipReference>()
        let originals = try buildTrashPlan(group.members.map { .asset(.materials, $0) }, references: &references,
                                           materialGroupClaims: claims)
        if let issue = originals.issues.first { throw GroupFolderError.unavailable(issue.message) }
        guard originals.canExecute, originals.sharing.isEmpty,
              let file = originals.groups.first(where: { $0.target == .asset(.materials, group.representative) })?.entries.first?.file,
              let root = originals.folders.location(of: file.path)?.path else { throw GroupFolderError.scope }

        let parent = file.deletingLastPathComponent()
        let inGroupFolder = parent.path != root && existing?.name == parent.lastPathComponent
        let reuse = inGroupFolder && group.name == parent.lastPathComponent
        let base = inGroupFolder ? parent.deletingLastPathComponent() : parent
        let folder = reuse ? parent : base.appendingPathComponent(group.name, isDirectory: true)
        let plan = MaterialGroupFolderPlan(directory: folder, group: group, existing: existing,
                                            originals: originals, createDirectory: !reuse)
        guard !plan.sources.isEmpty else { throw GroupFolderError.alreadyTogether }
        guard reuse || TrashFileIdentity.missing(folder) else { throw GroupFolderError.conflict }
        let scope = originals.folders
        let sensitive = try base.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames == true
        func key(_ path: String) -> String {
            sensitive ? path : path.folding(options: .caseInsensitive, locale: Locale(identifier: "en_US_POSIX"))
        }
        let prefix = key(folder.path) + "/"
        guard scope.location(of: folder.path)?.path == root,
              !scope.allPaths.contains(where: { key($0) == key(folder.path) || key($0).hasPrefix(prefix) }),
              ![locations.support, locations.previews].contains(where: {
                  let area = key($0.resolvingSymlinksInPath().path) + "/"
                  return area.hasPrefix(prefix) || prefix.hasPrefix(area)
              }) else { throw GroupFolderError.scope }
        let reserved = Set(references.map { key($0.file.path) } + (try trashMarkers()).map { key($0.file.path) })
        var names = Set<String>()
        for source in originals.files {
            let target = plan.destination(source)
            guard scope.location(of: source.path)?.path == root,
                  scope.location(of: target.path)?.path == root,
                  CompanionPolicy.audio.acceptsCompanion(source) || scope.includes(target)
            else { throw GroupFolderError.scope }
            guard names.insert(key(target.lastPathComponent)).inserted,
                  source.path == target.path || (TrashFileIdentity.missing(target) && !reserved.contains(key(target.path)))
            else { throw GroupFolderError.conflict }
        }
        return plan
    }
}

extension Catalog {
    /// すべてのコピーと台帳の確定が済むまで移動元には触れない。中断後も未確認の原本は消さない。
    /// 戻り値は、確定後に元の場所にも残ったファイル。
    public func moveToGroupFolder(_ plan: MaterialGroupFolderPlan) throws -> [URL] {
        guard let lease = acquireTrashOperationLease() else { throw GroupFolderError.changed }
        defer { releaseTrashOperationLease(lease) }
        let folder = plan.directory
        var created: InboxCopy.DiskIdentity?
        var copies: [(source: TrashFileIdentity, copy: TrashFileIdentity)] = []
        do {
            try atomicEdit {
                guard try groupFolderPlan(plan.group, existing: plan.existing) == plan else { throw GroupFolderError.changed }
                if plan.createDirectory {
                    guard mkdir(folder.path, 0o755) == 0 else { throw GroupFolderError.conflict }
                    created = try InboxCopy.DiskIdentity(folder)
                }
                guard let values = try Inventory.checkedDirectory(folder, extraKeys: [.isHiddenKey, .isPackageKey]),
                      values.isHidden != true, values.isPackage != true else { throw GroupFolderError.scope }
                let destinationID = try InboxCopy.DiskIdentity(folder)
                let sources = Set(plan.sources.map(\.path))
                for original in plan.originals.identities where sources.contains(original.file.path) {
                    try Task.checkCancellation()
                    let destination = plan.destination(original.file)
                    guard original.matchesCurrent(requireWritableParent: true),
                          try InboxCopy.DiskIdentity(folder) == destinationID else { throw GroupFolderError.changed }
                    let (stamp, id) = try InboxCopy.copyExclusive(original.file, to: destination)
                    guard let copy = try? TrashFileIdentity.read(destination),
                          (try? ExportStamp(destination)) == stamp, (try? InboxCopy.DiskIdentity(destination)) == id
                    else { throw GroupFolderError.incomplete }
                    copies.append((original, copy))
                }
                guard copies.count == sources.count, try folders() == plan.originals.folders,
                      plan.originals.identities.allSatisfy({ $0.matchesCurrent(requireWritableParent: true) }),
                      plan.originals.neighborhoods.allSatisfy({ $0.matches(folders: plan.originals.folders, removing: []) }),
                      copies.allSatisfy({ $0.copy.matchesCurrent() }), trashLedgerMatches(fd: lease)
                else { throw GroupFolderError.changed }
                try storeGroupFolder(plan)
            }
        } catch {
            var incomplete = (error as? IntakeError) == .rollbackIncomplete
            for pair in copies.reversed() {
                if !pair.source.matchesCurrent() || !Self.removeVerifiedFile(pair.copy) { incomplete = true }
            }
            if let created, (try? InboxCopy.DiskIdentity(folder)) == created, rmdir(folder.path) != 0 { incomplete = true }
            if incomplete { throw GroupFolderError.incomplete }
            throw error
        }
        var remaining = [URL]()
        for pair in copies {
            if !trashLedgerMatches(fd: lease) || !pair.copy.matchesCurrent() || !Self.removeVerifiedFile(pair.source) {
                remaining.append(pair.source.file)
            }
        }
        return remaining
    }

    private static func removeVerifiedFile(_ file: TrashFileIdentity) -> Bool {
        let fd = open(file.file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        // exFAT の unlinkat にはディスク上の濁点の表記が必要。照合にも同じ名前を渡す。
        let name = (file.file.catalogFilePath as NSString).lastPathComponent
        var parent = stat(), value = stat()
        guard file.matchesCurrent(requireWritableParent: true),
              fstat(fd, &parent) == 0, (try? file.currentParent()) == TrashObjectIdentity(parent),
              fstatat(fd, name, &value, AT_SYMLINK_NOFOLLOW) == 0, file.matchesDescriptorStat(value)
        else { return false }
        return unlinkat(fd, name, 0) == 0
    }

    private func storeGroupFolder(_ plan: MaterialGroupFolderPlan) throws {
        guard let first = plan.originals.files.first else { throw GroupFolderError.changed }
        let inventory = Inventory.readSiblings(of: plan.destination(first), in: .materials, folders: plan.originals.folders)
        let targets = Set(plan.originals.files.map { plan.destination($0).path })
        guard inventory.state == .ready, targets.isSubset(of: Set((inventory.files + inventory.companionFiles).map(\.path)))
        else { throw GroupFolderError.changed }

        var bodies = [Int64: URL]()
        var choices = [Int64: [CompanionRole: CompanionChoice]]()
        for entry in plan.originals.groups {
            guard case .asset(.materials, let id) = entry.target,
                  let body = entry.entries.first?.file else { throw GroupFolderError.changed }
            let destination = plan.destination(body)
            let updated = try db.query("UPDATE assets SET path=? WHERE id=? AND area='materials' AND path=? RETURNING id",
                                       [destination.catalogFilePath, String(id), body.catalogFilePath]) { sqlite3_column_int64($0, 0) }
            guard updated == [id] else { throw GroupFolderError.changed }
            if !CompanionPolicy.audio.acceptsBody(body) { continue }
            bodies[id] = destination
            for relation in entry.relations {
                var choice = relation.choice
                if case .selected(let file) = choice {
                    let path = plan.destination(file).path
                    guard let match = inventory.companionFiles.first(where: { $0.path == path }) else { throw GroupFolderError.changed }
                    choice = .selected(match)
                }
                choices[id, default: [:]][relation.role] = choice
            }
        }
        if !bodies.isEmpty {
            let resolved = CompanionPolicy.audio.resolve(bodies: bodies, files: inventory.companionFiles, choices: choices)
            for entry in plan.originals.groups where !entry.relations.isEmpty {
                guard case .asset(.materials, let id) = entry.target, let relations = resolved[id],
                      entry.relations.count == relations.count,
                      zip(entry.relations, relations).allSatisfy({ before, after in
                          before.role == after.role && !after.needsReview && before.file.map { plan.destination($0).path } == after.file?.path
                      }) else { throw GroupFolderError.conflict }
                try saveCompanionRecord(relations, id: id)
            }
            let moved = try assets(in: .materials).filter { bodies[$0.id] != nil }
            for item in moved {
                let actual = try CompanionPolicy.audio.currentRelations(for: item, folders: plan.originals.folders) {
                    try companionRecord(at: $0)
                }
                guard actual == item.companions else { throw GroupFolderError.conflict }
            }
        }
        if plan.group != plan.existing { try storeGroup(plan.group, id: plan.group.id) }
    }
}
