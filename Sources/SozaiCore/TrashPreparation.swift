import Foundation
import SQLite3

private struct TrashOwner: Hashable {
    let target: TrashTarget?
    let label: String
}

/// 台帳の参照先。移動先 URL に使わず、途中で別の組の参照が変わった場合の再照合にも使う。
struct TrashOwnershipReference: Hashable, Sendable {
    let file: URL
    let target: TrashTarget?
    let label: String

    func conflict(with remaining: [TrashObjectIdentity: URL]) -> TrashIssue? {
        switch TrashFileIdentity.referencedObject(file) {
        case .present(let object):
            return remaining[object].map { TrashIssue($0, "選択外の「" + label + "」と原本を共有する状態に変わりました。") }
        case .missing:
            return nil
        case .uncertain:
            return TrashIssue(file, "登録済みの原本または関連ファイルの共有状況を確認できません。")
        }
    }
}

private func commonEntries(_ work: WorkInfo) -> [TrashEntry] {
    (work.cover.map { [TrashEntry(file: $0, role: .cover)] } ?? [])
        + work.subtitles.map { TrashEntry(file: $0, role: .subtitle) }
        + work.related.map { TrashEntry(file: $0, role: .related) }
}

private func claimedFiles(_ relation: CompanionRelation) -> [URL] {
    switch relation.choice {
    case .excluded: []
    case .selected(let file): [file]
    case .automatic: relation.file.map { [$0] } ?? (relation.needsReview ? relation.candidates + (relation.awaitingRestore.map { [$0] } ?? []) : [])
    }
}

/// 復元によるファイル名の合成・分解だけを許容する。手動指定と自動判定は区別する。
private func sameCompanions(_ lhs: [CompanionRelation], _ rhs: [CompanionRelation]) -> Bool {
    func sameURL(_ a: URL?, _ b: URL?) -> Bool {
        if a == b { return true }
        guard let a, let b, a.isFileURL, b.isFileURL, a.path == b.path,
              let original = a.absoluteString.removingPercentEncoding else { return false }
        return original == b.absoluteString.removingPercentEncoding
    }
    return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { a, b in
        guard a.role == b.role, !a.needsReview, !b.needsReview,
              a.awaitingRestore == nil, b.awaitingRestore == nil, sameURL(a.file, b.file),
              a.candidates.count == b.candidates.count,
              zip(a.candidates, b.candidates).allSatisfy({ sameURL($0, $1) }) else { return false }
        if case .selected(let x) = a.choice, case .selected(let y) = b.choice { return sameURL(x, y) }
        return a.choice == b.choice
    }
}

/// 関連付けの参照先だけを照合する。原本としてゴミ箱へ渡す URL は変換せず、別途厳密に検証する。
private func referencePath(_ file: URL) -> String {
    guard file.isFileURL else { return file.absoluteString }
    let fresh = URL(fileURLWithPath: file.path).resolvingSymlinksInPath().standardizedFileURL
    return (try? fresh.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath) ?? fresh.path
}

extension Catalog {
    /// 台帳を更新せず、現在の組・共有・原本の同一性を確認画面用に採取する。
    public func prepareTrash(_ requests: [TrashTarget], materialGroupClaims: MaterialGroupClaims? = nil) throws -> TrashPlan {
        try db.execute("BEGIN")
        defer { try? db.execute("ROLLBACK") }
        var references = Set<TrashOwnershipReference>()
        return try buildTrashPlan(requests, references: &references, materialGroupClaims: materialGroupClaims)
    }

    func buildTrashPlan(_ requests: [TrashTarget], references: inout Set<TrashOwnershipReference>, ignoringIntent: String? = nil, materialGroupClaims: MaterialGroupClaims? = nil) throws -> TrashPlan {
        let scope = try folders()
        let assets = try Library.allCases.flatMap { try self.recordedAssets(in: $0) }
        let byID = Dictionary(uniqueKeysWithValues: assets.map { ($0.id, $0) })
        let paths = Dictionary(grouping: assets, by: { $0.file.path })
        let versions = try versionsWithUsage()
        let byVersion = Dictionary(uniqueKeysWithValues: versions.map { ($0.id, $0) })
        let registered = try works()
        let waitingTrash = Dictionary(grouping: try trashMarkers().filter { ignoringIntent == nil || $0.operation != ignoringIntent }, by: \.asset)
        let aliases = try redundantAudioRecords(paths, versions: versions, waiting: Set(waitingTrash.keys))
        let byPath = paths.compactMapValues { records -> Asset? in
            let owners = records.filter { !aliases.contains($0.id) }
            return owners.count == 1 ? owners.first : nil
        }
        let workContext = try workTransferContext(versions: versions, folders: scope, ignoringIntent: ignoringIntent)
        var seen = Set<TrashTarget>()
        let targets = requests.filter { seen.insert($0).inserted }
        var groupedTargets = Set<TrashTarget>()
        var groups: [TrashGroup] = [], issues: [TrashIssue] = []
        if let materialGroupClaims, try currentMaterialGroupClaims(materialGroupClaims, ignoringIntent: ignoringIntent) != materialGroupClaims {
            issues.append(TrashIssue(nil, "素材グループの所属が変わりました。選び直してください。"))
        }
        func append(_ group: TrashGroup) {
            if groupedTargets.insert(group.target).inserted { groups.append(group) }
        }

        func materialOrTake(_ asset: Asset, target: TrashTarget) throws {
            let inventory = Inventory.readSiblings(of: asset.file, in: asset.library, folders: scope)
            if inventory.state != .ready || !scope.includes(asset.file) || !inventory.files.contains(where: { $0.path == asset.file.path }) {
                issues.append(TrashIssue(asset.file, "本体の保管先または原本を確認できません。"))
            }
            if let pending = waitingTrash[asset.id], !pending.isEmpty {
                for mark in pending {
                    issues.append(TrashIssue(mark.file, "ゴミ箱に移した元の原本が復元済みか確認できません。再読み込みしてください。"))
                }
            }
            let relations = asset.companions
            if let policy = CompanionPolicy(library: asset.library), policy.acceptsBody(asset.file) {
                let current = try policy.currentRelations(for: asset, folders: scope) { try companionRecord(at: $0) }
                if current != relations {
                    issues.append(TrashIssue(asset.file, "付属の対応が変わりました。再読み込みしてください。"))
                }
            }
            if relations.contains(where: \.needsReview) {
                issues.append(TrashIssue(asset.file, "付属の組み合わせが未確定です。"))
            }
            let parts = relations.compactMap { relation in
                relation.needsReview ? nil : relation.file.map { TrashEntry(file: $0, role: TrashRole(relation.role)) }
            }
            append(TrashGroup(target: target, title: asset.rowTitle,
                entries: [TrashEntry(file: asset.file, role: .body)] + parts,
                relations: relations, workGroup: nil))
        }

        func workVersion(_ version: WorkVersion?, candidate: Asset? = nil, target: TrashTarget, title: String) {
            guard let body = version?.video ?? candidate?.file else { return }
            if let marks = waitingTrash[target.markerAsset] {
                for mark in marks where mark.role == .body || mark.role == .drt {
                    issues.append(TrashIssue(mark.file, "以前の原本を復元済みか確認できません。"))
                }
            }
            let group = workContext.current(body)
            if group.relation.needsReview || group.version != version?.id
                || (candidate != nil && scope.owner(of: body.path) != .works) {
                issues.append(TrashIssue(group.recordedDRT ?? body, body.lastPathComponent + "：完成動画と DRT の組を確認できません。"))
            }
            let entries = [TrashEntry(file: body, role: .body)] +
                (group.relation.file.map { [TrashEntry(file: $0, role: .drt)] } ?? [])
            append(TrashGroup(target: target, title: title, entries: entries,
                relations: [group.relation], workGroup: group))
        }

        for target in targets {
            switch target {
            case .asset(let area, let id):
                guard area != .works, let asset = byID[id], asset.library == area else {
                    issues.append(TrashIssue(nil, "素材または撮影テイクの対象を確認できません。"))
                    continue
                }
                try materialOrTake(asset, target: target)
            case .version(let work, let id):
                guard let version = byVersion[id], version.work == work, let info = registered[work] else {
                    issues.append(TrashIssue(nil, "作品の版を確認できません。")); continue
                }
                workVersion(version, target: target, title: info.name + " ／ " + version.name)
            case .work(let id):
                let children = versions.filter { $0.work == id }
                guard let info = registered[id], !children.isEmpty else {
                    issues.append(TrashIssue(nil, "作品全体の範囲を確認できません。")); continue
                }
                for version in children {
                    workVersion(version, target: .version(work: id, version: version.id),
                                title: info.name + " ／ " + version.name)
                }
                // 旧版で作品の関連ファイルに登録した編集元も、作品と一緒には移動しない。
                let parts = commonEntries(info).filter { MediaType($0.file) != .project }
                for mark in waitingTrash[id] ?? [] where [.cover, .subtitle, .related].contains(mark.role) {
                    issues.append(TrashIssue(mark.file, "作品共通の元の原本を復元済みか確認できません。"))
                }
                if !parts.isEmpty {
                    append(TrashGroup(target: target, title: info.name + " ／ 作品共通", entries: parts, relations: [], workGroup: nil))
                }
            case .candidate(let id):
                guard let asset = byID[id], asset.library == .works, registered[id] == nil, byVersion[id] == nil else {
                    issues.append(TrashIssue(nil, "未登録の完成動画を確認できません。")); continue
                }
                workVersion(nil, candidate: asset, target: target, title: asset.rowTitle)
            }
        }

        var seenPaths = Set<String>()
        let files = groups.flatMap(\.entries).map(\.file).filter { seenPaths.insert($0.path).inserted }
        if files.isEmpty { issues.append(TrashIssue(nil, "移動対象がありません。")) }
        let selectedPaths = Set(files.map(\.path))
        let protected = [referencePath(locations.support), referencePath(locations.previews)]
        for file in files where protected.contains(where: { file.path == $0 || file.path.hasPrefix($0 + "/") }) {
            issues.append(TrashIssue(file, "アプリの台帳またはキャッシュ領域は移動できません。"))
        }
        var identities: [TrashFileIdentity] = []
        for file in files {
            do {
                let identity = try TrashFileIdentity.read(file, requireWritableParent: true)
                if identities.contains(where: { $0.object == identity.object }) {
                    issues.append(TrashIssue(file, "別のパスと原本の実体を共有しています。"))
                }
                identities.append(identity)
            } catch { issues.append(TrashIssue(file, error.localizedDescription)) }
        }
        let pathsByObject = Dictionary(grouping: identities, by: \.object).mapValues { $0.map { $0.file.path } }
        var owners = [String: Set<TrashOwner>]()
        var unresolvedReferences = Set<URL>()
        func claim(_ file: URL, _ target: TrashTarget?, _ label: String) {
            let claimant = TrashOwner(target: target, label: label)
            references.insert(TrashOwnershipReference(file: file, target: target, label: label))
            if selectedPaths.contains(file.path) {
                owners[file.path, default: []].insert(claimant)
                return
            }
            // 台帳の記録時に正規化した本体・関連パスも、今は別の親やリンクを
            // 経由し得る。全登録済みの帰属を実体で照合する（移動の URL は変えない）。
            switch TrashFileIdentity.referencedObject(file) {
            case .present(let object):
                for path in pathsByObject[object] ?? [] { owners[path, default: []].insert(claimant) }
            case .missing:
                break
            case .uncertain:
                if unresolvedReferences.insert(file).inserted {
                    issues.append(TrashIssue(file, "登録済みの原本または関連ファイルの共有状況を確認できません。"))
                }
            }
        }
        func owner(_ asset: Asset) -> TrashTarget {
            if asset.library != .works { return .asset(asset.library, asset.id) }
            if let version = byVersion[asset.id] { return .version(work: version.work, version: version.id) }
            return .candidate(asset.id)
        }
        func ownerLabel(_ asset: Asset) -> String {
            if let version = byVersion[asset.id], let work = registered[version.work] { return work.name + " ／ " + version.name }
            return asset.rowTitle + " (" + asset.file.deletingLastPathComponent().lastPathComponent + ")"
        }
        for asset in assets where !aliases.contains(asset.id) {
            let key = owner(asset), label = ownerLabel(asset)
            claim(asset.file, key, label)
            for relation in asset.companions {
                for file in claimedFiles(relation) { claim(file, key, label) }
            }
        }
        for version in versions {
            if let drt = version.drt {
                let label = (registered[version.work]?.name ?? "作品") + " ／ " + version.name
                claim(drt, .version(work: version.work, version: version.id), label)
            }
        }
        for (id, info) in registered {
            for entry in commonEntries(info) { claim(entry.file, .work(id), info.name + " ／ 作品共通") }
            if info.project.hasPrefix("/") {
                claim(URL(fileURLWithPath: info.project), nil, info.name + " ／ 編集プロジェクト")
            }
        }
        // 別の本体としてまだ登録されていない同階層の候補も、既存の判定規則で調べる。
        // 確認画面に列挙する原本は上の明示したグループだけ。ディレクトリ全体は対象にしない。
        for file in files {
            guard let area = scope.owner(of: file.path) else { continue }
            let inventory = Inventory.readSiblings(of: file, in: area, folders: scope, timelines: area == .works)
            guard inventory.state == .ready else {
                issues.append(TrashIssue(file, "管理先の共有状況を確認できません。")); continue
            }
            if inventory.files.contains(file), byPath[file.path] == nil {
                // DRT は作品本体ではない。それ以外は管理先の未登録本体であり得る。
                if area != .works || MediaType(file) == .video { claim(file, nil, "管理先の未登録の本体") }
            }
            if let policy = CompanionPolicy(library: area), policy.acceptsCompanion(file) {
                let bodies = Dictionary(uniqueKeysWithValues: inventory.files.filter { body in
                    policy.roles.contains { role in policy.matches(body, file: file, role: role) }
                }.map { ($0.path, $0) })
                var choices = [String: [CompanionRole: CompanionChoice]]()
                for body in bodies.values {
                    if let known = try companionRecord(at: body) {
                        choices[body.path] = Dictionary(uniqueKeysWithValues: known.2.map { ($0.role, $0.choice) })
                    }
                }
                let resolved = policy.resolve(bodies: bodies, files: inventory.companionFiles, choices: choices)
                for (path, relations) in resolved where relations.contains(where: { claimedFiles($0).contains(file) }) {
                    let known = byPath[path].flatMap { $0.library == area ? $0 : nil }
                    claim(file, known.map(owner), known.map(ownerLabel) ?? URL(fileURLWithPath: path).lastPathComponent + " ／ 未登録")
                }
            } else if area == .works, MediaType(file) == .timeline {
                let matching = ExportCandidates.grouped(inventory.files)[ExportCandidates.key(file)]?.videos ?? []
                for video in matching {
                    let group = workContext.current(video)
                    if claimedFiles(group.relation).contains(file) {
                        let known = byPath[video.path].flatMap { $0.library == .works ? $0 : nil }
                        claim(file, known.map(owner), known.map(ownerLabel) ?? video.lastPathComponent + " ／ 未登録")
                    }
                }
            }
        }
        var sharing: [TrashSharing] = []
        for file in files {
            let claims = owners[file.path] ?? []
            let outside = claims.contains { claim in claim.target.map { !groupedTargets.contains($0) } ?? true }
            if outside || claims.count > 1 {
                sharing.append(TrashSharing(file: file, owners: claims.map(\.label).sorted(), includesUnselected: outside))
            }
            if outside { issues.append(TrashIssue(file, "選択していない本体・作品または保管対象と共有しています。")) }
        }

        let assetPaths = byID.mapValues { $0.file.path }
        var usage: [TrashUsageWarning] = []
        for version in versions {
            guard let work = registered[version.work] else { continue }
            let paths = Set((version.history.used + version.history.pending).flatMap { entry -> [String] in
                [entry.asset.flatMap { assetPaths[$0] }, entry.path.flatMap { $0.hasPrefix("/") ? referencePath(URL(fileURLWithPath: $0)) : nil }].compactMap { $0 }
            })
            let used = files.filter { paths.contains($0.path) }
            if !used.isEmpty {
                usage.append(TrashUsageWarning(work: version.work, version: version.id, title: work.name,
                                               versionName: version.name, files: used))
            }
        }
        var neighborhoods: [TrashNeighborhood] = []
        for file in files {
            guard let area = scope.owner(of: file.path), TrashNeighborhood.applies(file, area: area) else { continue }
            if let neighborhood = TrashNeighborhood.read(file, area: area, folders: scope) {
                neighborhoods.append(neighborhood)
            } else { issues.append(TrashIssue(file, "周囲の候補を確認できません。")) }
        }
        return TrashPlan(authority: trashAuthority, folders: scope, targets: targets, groups: groups, files: files,
                         issues: issues, usage: usage, sharing: sharing, identities: identities, neighborhoods: neighborhoods, materialGroupClaims: materialGroupClaims)
    }

    /// 旧版で同じ WAV に濁点の異なる台帳行ができた場合の帰属確認。台帳行は残す。
    /// 原本、付属、情報が同じで、独立した参照のない重複だけを同じ所有者として扱う。
    private func redundantAudioRecords(_ paths: [String: [Asset]], versions: [WorkVersion],
                                       waiting: Set<Int64>) throws -> Set<Int64> {
        let duplicates = paths.values.filter { $0.count > 1 }
        guard !duplicates.isEmpty else { return [] }
        let book = try licenses()
        let protected = try unregisteredMaterialIDs().union(waiting)
            .union(materialGroups().flatMap(\.members))
            .union(versions.flatMap { ($0.history.used + $0.history.pending).compactMap(\.asset) })
        var redundant = Set<Int64>()
        for records in duplicates {
            guard let file = records.first?.file, CompanionPolicy.audio.acceptsBody(file),
                  let id = try companionRecord(at: file)?.0, let owner = records.first(where: { $0.id == id }),
                  owner.library == .materials, !waiting.contains(id),
                  let identity = try? TrashFileIdentity.read(file) else { continue }
            for record in records where record.id != id {
                guard record.library == owner.library, !protected.contains(record.id),
                      book.effective(.asset(record.id)) == nil, record.audioProjects.isEmpty,
                      sameCompanions(record.companions, owner.companions), record.posting == owner.posting,
                      record.favorite == owner.favorite, record.title == owner.title, record.note == owner.note,
                      record.source == owner.source, record.author == owner.author, record.acquired == owner.acquired,
                      record.tags == owner.tags else { continue }
                let raw = try db.query("SELECT path FROM assets WHERE id=?", [String(record.id)]) {
                    String(cString: sqlite3_column_text($0, 0))
                }.first
                var value = stat()
                guard let raw, raw == file.path, lstat(raw, &value) == 0,
                      identity.matchesDescriptorStat(value) else { continue }
                redundant.insert(record.id)
            }
        }
        return redundant
    }
}

/// 途中で別の候補が増減していないことを、承認済みの移動分だけを差し引いて確かめる。
/// 確認済みの本体が既に移動されても、元の名前を基準にするので新しい候補を見逃さない。
struct TrashNeighborhood: Equatable, Sendable {
    let anchor: URL
    let area: Library
    let members: Set<String>

    static func applies(_ file: URL, area: Library) -> Bool {
        if let policy = CompanionPolicy(library: area) {
            return policy.acceptsBody(file) || policy.acceptsCompanion(file)
        }
        return area == .works && [.video, .timeline].contains(MediaType(file))
    }

    static func read(_ file: URL, area: Library, folders: LibraryFolders) -> Self? {
        let inventory = Inventory.readSiblings(of: file, in: area, folders: folders, timelines: area == .works)
        guard inventory.state == .ready else { return nil }
        var members = Set<String>()
        if let policy = CompanionPolicy(library: area) {
            if policy.acceptsBody(file) {
                members.formUnion(inventory.files.filter { policy.canShareCandidates(file, $0) }.map(\.path))
                members.formUnion(inventory.companionFiles.filter { part in
                    policy.roles.contains { policy.matches(file, file: part, role: $0) }
                }.map(\.path))
            } else {
                members.formUnion(inventory.files.filter { body in
                    policy.roles.contains { policy.matches(body, file: file, role: $0) }
                }.map(\.path))
                members.formUnion(inventory.companionFiles.filter { $0 == file }.map(\.path))
            }
        } else if let group = ExportCandidates.grouped(inventory.files)[ExportCandidates.key(file)] {
            members.formUnion((group.videos + group.timelines).map(\.path))
        }
        return Self(anchor: file, area: area, members: members)
    }

    func matches(folders: LibraryFolders, removing moved: Set<String>) -> Bool {
        Self.read(anchor, area: area, folders: folders)?.members == members.subtracting(moved)
    }
}
