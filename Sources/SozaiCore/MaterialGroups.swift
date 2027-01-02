import Foundation
import SQLite3

/// 原本の台帳 ID を参照するだけの一覧グループ。素材情報・使用履歴とは独立。
public struct MaterialGroup: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
    public let representative: Int64
    public let members: [Int64]
}

public struct MaterialGroupSnapshot: Equatable, Sendable {
    public let record: MaterialGroup
    public let members: [Asset]
    public let hidden: Set<Int64>
    public let unavailable: Set<Int64>
    public let inScope: Bool

    public var active: [Asset] { members.filter { !hidden.contains($0.id) } }
    public var representative: Asset? {
        active.first { $0.id == record.representative } ?? active.first
    }
    public var title: String { record.name.isEmpty ? (representative?.displayName ?? members.first?.displayName ?? "グループ") : record.name }

    func removingMoved(_ ids: Set<Int64>) -> Self {
        Self(record: record, members: members, hidden: hidden.union(ids.intersection(record.members)),
             unavailable: unavailable.union(ids.intersection(record.members)), inScope: inScope)
    }
}

public enum MaterialGroupError: Error { case invalid, mixedKinds, alreadyGrouped, stale }

struct MaterialGroupEdit: Sendable {
    let before: MaterialGroup?
    let after: MaterialGroup?
}

extension Catalog {
    public func materialGroups() throws -> [MaterialGroup] {
        let headers = try db.query("SELECT id,name,representative FROM material_groups ORDER BY rowid") { row in
            guard let id = UUID(uuidString: String(cString: sqlite3_column_text(row, 0))) else { throw CatalogError.invalidRow }
            return (id, String(cString: sqlite3_column_text(row, 1)), sqlite3_column_int64(row, 2))
        }
        let members = try db.query("SELECT group_id,asset FROM material_group_members ORDER BY group_id,position") { row in
            guard let group = UUID(uuidString: String(cString: sqlite3_column_text(row, 0))) else { throw CatalogError.invalidRow }
            return (group, sqlite3_column_int64(row, 1))
        }
        let index = Dictionary(grouping: members, by: { $0.0 }).mapValues { $0.map(\.1) }
        let records = try headers.map { id, name, representative in
            guard let ids = index[id], ids.count >= 2, ids.contains(representative) else { throw CatalogError.invalidRow }
            return MaterialGroup(id: id, name: name, representative: representative, members: ids)
        }
        guard Set(index.keys) == Set(records.map(\.id)) else { throw CatalogError.invalidRow }
        return records
    }

    private func groupName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.contains("\u{0}") else { throw MaterialGroupError.invalid }
        return name
    }

    func validateNewMembers(_ ids: [Int64], existing: MaterialGroup? = nil,
                            records: [MaterialGroup]) throws {
        guard Set(ids).count == ids.count else { throw MaterialGroupError.invalid }
        let occupied = Set(records.filter { $0.id != existing?.id }.flatMap(\.members))
        guard occupied.isDisjoint(with: ids) else { throw MaterialGroupError.alreadyGrouped }
        let known = try db.query("SELECT id,area,path FROM assets") { row in
            (sqlite3_column_int64(row, 0), String(cString: sqlite3_column_text(row, 1)),
             MediaType(URL(fileURLWithPath: String(cString: sqlite3_column_text(row, 2)))))
        }
        let byID = Dictionary(uniqueKeysWithValues: known.map { ($0.0, ($0.1, $0.2)) })
        let old = Set(existing?.members ?? [])
        // 復元待ち原本を新しいグループへ移さない。旧所属は明示解除まで保つ。
        let held = try unregisteredMaterialIDs().union(trashMarkers().filter { $0.library == .materials && $0.role == .body }.map(\.asset))
        guard ids.filter({ !old.contains($0) }).allSatisfy({ byID[$0]?.0 == Library.materials.rawValue && !held.contains($0) }) else {
            throw MaterialGroupError.invalid
        }
        guard ids.allSatisfy({ byID[$0] != nil }) else { throw MaterialGroupError.invalid }
        let types = Set(ids.compactMap { byID[$0]?.1 })
        guard types.count <= 1 else { throw MaterialGroupError.mixedKinds }
        if existing == nil { guard types.count == 1, ids.allSatisfy({ byID[$0] != nil }) else { throw MaterialGroupError.invalid } }
    }

    func storeGroup(_ group: MaterialGroup?, id: UUID) throws {
        _ = try db.query("DELETE FROM material_group_members WHERE group_id=?", [id.uuidString]) { _ in () }
        _ = try db.query("DELETE FROM material_groups WHERE id=?", [id.uuidString]) { _ in () }
        guard let group else { return }
        guard group.id == id, group.members.count >= 2, group.members.contains(group.representative),
              Set(group.members).count == group.members.count else { throw MaterialGroupError.invalid }
        _ = try db.query("INSERT INTO material_groups(id,name,representative) VALUES(?,?,?)",
                         [id.uuidString, group.name, String(group.representative)]) { _ in () }
        for (position, member) in group.members.enumerated() {
            _ = try db.query("INSERT INTO material_group_members(asset,group_id,position) VALUES(?,?,?)",
                             [String(member), id.uuidString, String(position)]) { _ in () }
        }
    }

    /// Finder とアプリからの取り込みを同じ走査で扱う。直下の単品と、明示的に外した既存素材は巻き込まない。
    func groupArrivals(_ arrivals: Set<Int64>, files: [Int64: URL], root: String) throws {
        guard !arrivals.isEmpty else { return }
        struct Bucket: Hashable {
            let folder: URL
            let type: MediaType
        }
        let buckets = Dictionary(grouping: files) { entry in
            Bucket(folder: entry.value.deletingLastPathComponent(), type: MediaType(entry.value))
        }
        let groups = try materialGroups()
        let owners = Dictionary(uniqueKeysWithValues: groups.flatMap { group in group.members.map { ($0, group) } })
        for (bucket, entries) in buckets where bucket.folder.path != root && entries.count > 1 {
            let new = entries.filter { arrivals.contains($0.key) && owners[$0.key] == nil }
                .sorted { $0.value.lastPathComponent.localizedStandardCompare($1.value.lastPathComponent) == .orderedAscending }
                .map(\.key)
            guard !new.isEmpty else { continue }
            let ids = entries.map(\.key)
            let name = bucket.folder.lastPathComponent
            let existing = ids.compactMap { owners[$0] }
            if let group = existing.first {
                guard group.name == name, existing.allSatisfy({ $0.id == group.id }),
                      group.members.allSatisfy({ files[$0]?.deletingLastPathComponent() == bucket.folder }) else { continue }
                try storeGroup(MaterialGroup(id: group.id, name: name, representative: group.representative,
                                             members: group.members + new), id: group.id)
            } else {
                // Finder のコピー途中で先に1件だけ検出した場合も次の走査でまとめる。
                let previous = ids.filter { !arrivals.contains($0) }
                guard previous.count <= 1 else { continue }
                let members = previous + new
                let group = MaterialGroup(id: UUID(), name: name, representative: members[0], members: members)
                try storeGroup(group, id: group.id)
            }
        }
    }

    public func createMaterialGroup(members: [Int64], representative: Int64, name: String = "") throws -> EditReceipt {
        let name = try groupName(name)
        guard members.count >= 2, members.contains(representative) else { throw MaterialGroupError.invalid }
        let group = MaterialGroup(id: UUID(), name: name, representative: representative, members: members)
        try atomicEdit {
            try validateNewMembers(members, records: materialGroups())
            try storeGroup(group, id: group.id)
        }
        return EditReceipt(changes: [], materialGroups: [MaterialGroupEdit(before: nil, after: group)])
    }

    /// 変更前の所属/代表/名前全体と照合。削除は台帳上のグループだけに作用する。
    public func editMaterialGroup(_ expected: MaterialGroup, adding: [Int64] = [], removing: Set<Int64> = [],
                                  name: String? = nil, representative: Int64? = nil, dissolve: Bool = false,
                                  materialGroupClaims: MaterialGroupClaims? = nil) throws -> EditReceipt? {
        guard !dissolve || (adding.isEmpty && removing.isEmpty && name == nil && representative == nil),
              removing.isSubset(of: Set(expected.members)), Set(adding).isDisjoint(with: expected.members) else {
            throw MaterialGroupError.invalid
        }
        let members = expected.members.filter { !removing.contains($0) } + adding
        if let representative, !members.contains(representative) { throw MaterialGroupError.invalid }
        guard adding.isEmpty || members.count >= 2 else { throw MaterialGroupError.invalid }
        var next: MaterialGroup?
        try atomicEdit {
            if let materialGroupClaims { try verifyMaterialGroupClaims(materialGroupClaims) }
            let current = try materialGroups()
            guard current.first(where: { $0.id == expected.id }) == expected else { throw MaterialGroupError.stale }
            if !dissolve && members.count >= 2 {
                try validateNewMembers(members, existing: expected, records: current)
                let eligible = Set(try db.query("SELECT id FROM assets WHERE area='materials'") { sqlite3_column_int64($0,0) })
                    .subtracting(try trashMarkers().filter { $0.role == .body }.map(\.asset))
                    .subtracting(try unregisteredMaterialIDs())
                // 旧代表の所属を明示解除した場合のみ、残った有効メンバーを優先して選ぶ。
                let chosen = representative ?? (members.contains(expected.representative) ? expected.representative
                    : members.first { eligible.contains($0) } ?? members.first)
                guard let chosen else { throw MaterialGroupError.invalid }
                if representative != nil && representative != expected.representative {
                    guard eligible.contains(chosen) else { throw MaterialGroupError.invalid }
                }
                next = MaterialGroup(id: expected.id, name: try groupName(name ?? expected.name),
                                     representative: chosen, members: members)
            }
            if next != expected { try storeGroup(next, id: expected.id) }
        }
        guard next != expected else { return nil }
        return EditReceipt(changes: [], materialGroups: [MaterialGroupEdit(before: expected, after: next)])
    }

    func undoMaterialGroups(_ edits: [MaterialGroupEdit]) throws {
        for edit in edits {
            guard let id = edit.before?.id ?? edit.after?.id else { throw CatalogError.invalidRow }
            let records = try materialGroups()
            guard records.first(where: { $0.id == id }) == edit.after else { throw MaterialGroupError.stale }
            if let before = edit.before {
                let others = Set(records.filter { $0.id != id }.flatMap(\.members))
                guard others.isDisjoint(with: before.members) else { throw MaterialGroupError.alreadyGrouped }
            }
            try storeGroup(edit.before, id: id)
        }
    }

    func withMaterialGroups(_ scan: ScanResult) throws -> ScanResult {
        let records = try materialGroups()
        guard !records.isEmpty else { return scan }
        let folders = try folders()
        let raw = try addingAppearances(ScanResult(state: scan.state, items: recordedAssets(in: .materials))).items
        let known = Dictionary(uniqueKeysWithValues: raw.map { ($0.id, $0) })
        let shown = Dictionary(uniqueKeysWithValues: scan.items.map { ($0.id, $0) })
        let hiddenIDs = try hiddenMembers(of: records, folders: folders)
        var result = scan
        result.materialGroups = records.map { record in
            let members = record.members.compactMap { shown[$0] ?? known[$0] }
            let hidden = hiddenIDs.intersection(record.members)
            let unavailable = Set(record.members.filter { shown[$0].map(scan.isReady) != true })
            return MaterialGroupSnapshot(record: record, members: members, hidden: hidden, unavailable: unavailable,
                inScope: members.contains { !hidden.contains($0.id) && (shown[$0.id] != nil || folders.owner(of: $0.file.path) == .materials) })
        }
        return result
    }
}

/// 共通の表示行/操作範囲。代表行は実素材のまま、グループ ID や架空原本を台帳操作に渡さない。
public struct MaterialGroupProjection: Sendable {
    public let rows: [Asset]
    public let matchedCount: Int
    public let matching: Set<Int64>
    public let headers: [Int64: MaterialGroupSnapshot]
    public let memberships: [Int64: MaterialGroupSnapshot]
    public let collapsed: [Int64: [Asset]]
    public let expanded: Set<UUID>
    public let groups: [MaterialGroupSnapshot]
    private let unavailableIDs: Set<Int64>
    private let groupedIDs: Set<Int64>

    public init(items: [Asset], groups: [MaterialGroupSnapshot], query: LibraryQuery,
                expanded: Set<UUID> = [], durations: [Int64: Double] = [:], files: [Int64: SearchFileInfo] = [:]) {
        self.groups = groups
        self.expanded = expanded
        unavailableIDs = Set(groups.flatMap(\.unavailable))
        groupedIDs = Set(groups.flatMap { $0.record.members })
        let relevant = groups.filter(\.inScope)
        var all = items, seen = Set(items.map(\.id))
        for group in relevant {
            for member in group.active where seen.insert(member.id).inserted { all.append(member) }
        }
        // ソート位置は固定代表の値を使い、非一致の代表でも検索によって並べ替えない。
        var unfiltered = LibraryQuery(); unfiltered.sort = query.sort
        all.sort { $0.id < $1.id }
        let ordered = unfiltered.results(in: all, durations: durations, files: files)
        let matches = query.results(in: all, durations: durations, files: files)
        let matching = Set(matches.map(\.id))
        var owners = [Int64: MaterialGroupSnapshot]()
        var representatives = [UUID: Int64]()
        for group in relevant {
            representatives[group.record.id] = group.representative?.id
            for member in group.active { owners[member.id] = group }
        }
        let byGroup = Dictionary(grouping: ordered.compactMap { item in
            owners[item.id].map { ($0.record.id, item) }
        }, by: { $0.0 }).mapValues { $0.map(\.1) }
        var rows = [Asset](), headers = [Int64: MaterialGroupSnapshot](), collapsed = [Int64: [Asset]]()
        var visibleMemberships = [Int64: MaterialGroupSnapshot]()
        for item in ordered {
            guard let group = owners[item.id] else {
                if matching.contains(item.id) { rows.append(item) }
                continue
            }
            guard representatives[group.record.id] == item.id else { continue }
            let members = byGroup[group.record.id] ?? []
            let hits = members.filter { matching.contains($0.id) }
            guard !hits.isEmpty else { continue }
            if members.count == 1 {
                rows.append(item); headers[item.id] = group; visibleMemberships[item.id] = group
            } else if expanded.contains(group.record.id) {
                rows += members
                if let first = members.first { headers[first.id] = group }
                for member in members { visibleMemberships[member.id] = group }
            } else {
                rows.append(item); headers[item.id] = group; visibleMemberships[item.id] = group
                collapsed[item.id] = hits
            }
        }
        self.rows = rows
        self.matching = matching
        matchedCount = matches.count
        self.headers = headers
        memberships = visibleMemberships
        self.collapsed = collapsed
    }

    public func targets(_ rows: [Asset], dragging: Bool = false) -> [Asset] {
        var seen = Set<Int64>()
        return rows.flatMap { row in dragging ? [row] : collapsed[row.id] ?? [row] }
            .filter { seen.insert($0.id).inserted }
    }

    /// 使用履歴などから個別原本へ移動する場合、代表行も実素材の行に変えてから選択する。
    public func expansionForIndividual(_ id: Int64) -> UUID? {
        groups.first { group in
            group.inScope && group.active.count > 1 && !expanded.contains(group.record.id)
                && group.active.contains { $0.id == id }
        }?.record.id
    }

    public func matchedMembers(_ group: MaterialGroupSnapshot) -> Int {
        group.active.filter { matching.contains($0.id) }.count
    }

    public func isUnavailable(_ asset: Asset) -> Bool {
        unavailableIDs.contains(asset.id)
    }

    public func canCreate(_ rows: [Asset]) -> Bool {
        rows.count >= 2 && canAdd(rows)
    }

    public func canAdd(_ rows: [Asset]) -> Bool {
        !rows.isEmpty && Set(rows.map(\.media)).count == 1 && rows.allSatisfy { row in
            row.library == .materials && !groupedIDs.contains(row.id)
        }
    }

    public func addDestinations(_ rows: [Asset]) -> [MaterialGroupSnapshot] {
        guard canAdd(rows), let media = rows.first?.media else { return [] }
        return groups.filter { $0.members.first?.media == media && $0.inScope }
    }
}

/// 確認した表示範囲の所属（未所属も含む）。別接続によるグループ変更を移動前に再照合する。
public struct MaterialGroupClaims: Equatable, Sendable {
    public let ids: Set<Int64>
    public let records: [MaterialGroup]
    public let hidden: Set<Int64>
}

public extension MaterialGroupProjection {
    func claims(for rows: [Asset]) -> MaterialGroupClaims {
        let ids = Set(rows.map(\.id) + targets(rows).map(\.id))
        let relevant = groups.filter { !ids.isDisjoint(with: $0.record.members) }
        return MaterialGroupClaims(ids: ids, records: relevant.map(\.record).sorted { $0.id.uuidString < $1.id.uuidString },
                                   hidden: Set(relevant.flatMap(\.hidden)))
    }
}

extension Catalog {
    func currentMaterialGroupClaims(_ expected: MaterialGroupClaims, ignoringIntent: String? = nil) throws -> MaterialGroupClaims {
        let records = try materialGroups().filter { !expected.ids.isDisjoint(with: $0.members) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        return try MaterialGroupClaims(ids: expected.ids, records: records,
            hidden: hiddenMembers(of: records, folders: folders(), ignoringIntent: ignoringIntent))
    }

    /// 一覧と編集・移動直前の所属確認で、解除済みや除外中の原本を同じように扱う。
    private func hiddenMembers(of records: [MaterialGroup], folders: LibraryFolders,
                               ignoringIntent: String? = nil) throws -> Set<Int64> {
        let members = Set(records.flatMap(\.members))
        guard !members.isEmpty else { return [] }
        let visible = try db.query("SELECT id, path FROM assets WHERE area='materials'") { row -> Int64? in
            let id = sqlite3_column_int64(row, 0)
            guard members.contains(id) else { return nil }
            let path = String(cString: sqlite3_column_text(row, 1))
            guard let (root, base) = folders.location(of: path), root == .materials,
                  folders[material: base].includes(URL(fileURLWithPath: path, isDirectory: false), in: base)
            else { return nil }
            return id
        }.compactMap { $0 }
        let held = try trashMarkers().filter {
            $0.library == .materials && $0.role == .body && (ignoringIntent == nil || $0.operation != ignoringIntent)
        }.map(\.asset)
        return members.subtracting(visible).union(members.intersection(held))
            .union(members.intersection(try unregisteredMaterialIDs()))
    }
}

extension Catalog {
    public func setMaterialFavorites(_ assets: [Asset], value: Bool, materialGroupClaims: MaterialGroupClaims? = nil) throws {
        try atomicEdit {
            if let materialGroupClaims { try verifyMaterialGroupClaims(materialGroupClaims) }
            for asset in assets {
                guard asset.library == .materials else { throw MaterialGroupError.invalid }
                let rows = try db.query("UPDATE assets SET favorite=? WHERE id=? AND area='materials' AND favorite=? RETURNING id",
                    [value ? "1" : "0", String(asset.id), asset.favorite ? "1" : "0"]) { sqlite3_column_int64($0, 0) }
                guard rows.first == asset.id else { throw CatalogError.unknownRecord }
            }
        }
    }
}

public extension Catalog {
    func verifyMaterialGroupClaims(_ expected: MaterialGroupClaims) throws {
        guard try currentMaterialGroupClaims(expected) == expected else { throw MaterialGroupError.stale }
    }
}

/// メニューからの所属解除は、名前・代表の設定画面を必要としない独立の確定操作。
public struct MaterialGroupImmediateEdit: Equatable, Sendable {
    public let expected: MaterialGroup
    public let removing: Set<Int64>
    public let dissolve: Bool
    public let claims: MaterialGroupClaims
}

public enum MaterialGroupMenuIntent: Equatable, Sendable {
    case settings(MaterialGroupSnapshot)
    case immediate(MaterialGroupImmediateEdit)
}

public extension BodyFileContext {
    func materialGroupIntent(for action: FileContextAction, projection: MaterialGroupProjection) -> MaterialGroupMenuIntent? {
        guard library == .materials, actions.contains(action),
              let first = rowIDs.first, let group = projection.memberships[first],
              rowIDs.allSatisfy({ projection.memberships[$0]?.record.id == group.record.id }) else { return nil }
        let rows = rowIDs.compactMap { id in projection.rows.first { $0.id == id } }
        guard rows.count == rowIDs.count, let claims = materialGroupClaims, claims == projection.claims(for: rows) else { return nil }
        switch action {
        case .manageGroup:
            return .settings(group)
        case .removeFromGroup:
            guard projection.expanded.contains(group.record.id), rowIDs.allSatisfy({ projection.collapsed[$0] == nil }) else { return nil }
            return .immediate(MaterialGroupImmediateEdit(expected: group.record, removing: Set(rowIDs), dissolve: false, claims: claims))
        case .dissolveGroup:
            return .immediate(MaterialGroupImmediateEdit(expected: group.record, removing: [], dissolve: true, claims: claims))
        default: return nil
        }
    }
}

public extension Catalog {
    /// 画面で選んだ同じグループとメンバーを、設定操作と共通の原子的な処理で解除する。
    func applyMaterialGroupImmediateEdit(_ edit: MaterialGroupImmediateEdit) throws -> EditReceipt? {
        try editMaterialGroup(edit.expected, removing: edit.removing, dissolve: edit.dissolve, materialGroupClaims: edit.claims)
    }
}
