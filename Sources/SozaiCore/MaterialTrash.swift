import Foundation

public enum TrashScope: String, CaseIterable, Equatable, Sendable {
    case selectedVersion = "選択中の版"
    case wholeWork = "作品全体"
}

/// 表示中の選択と版を固定する。作品全体への拡張は利用者の明示操作で新しく確認する。
public struct TrashSelection: Equatable, Sendable {
    public let library: Library
    public let scope: TrashScope
    public let materialGroupClaims: MaterialGroupClaims?
    private let entries: [Entry]

    private struct Body: Equatable, Sendable {
        let id: Int64
        let file: URL
    }
    private struct Entry: Equatable, Sendable {
        let id: Int64
        let body: URL
        let active: Body?
        let versions: [Body]
        let registered: Bool
    }

    public init?(library: Library, selection: AssetSelection, visible: [Asset],
                 activeVersions: [Int64: Int64] = [:], scope: TrashScope = .selectedVersion,
                 projection: MaterialGroupProjection? = nil) {
        let rows = selection.items(in: visible)
        let items = selection.operationTargets(in: visible, projection: projection)
        guard !items.isEmpty, items.allSatisfy({ $0.library == library }) else { return nil }
        guard library == .works || scope == .selectedVersion else { return nil }
        self.library = library
        self.scope = scope
        materialGroupClaims = projection?.claims(for: rows)
        entries = items.map { item in
            Entry(id: item.id, body: item.file,
                  active: item.activeVersion(preferred: activeVersions[item.id]).map { Body(id: $0.id, file: $0.video) },
                  versions: item.versions.map { Body(id: $0.id, file: $0.video) }, registered: item.work != nil)
        }
        guard library != .works || entries.allSatisfy({ !$0.registered || $0.active != nil }) else { return nil }
    }

    public var canChooseWholeWork: Bool { library == .works && entries.contains { $0.registered } }

    public var targets: [TrashTarget] {
        entries.map { entry in
            if library != .works { return .asset(library, entry.id) }
            guard let active = entry.active else { return .candidate(entry.id) }
            return scope == .wholeWork ? .work(entry.id) : .version(work: entry.id, version: active.id)
        }
    }

    public func matchesPlan(_ plan: TrashPlan) -> Bool {
        guard plan.targets == targets, plan.materialGroupClaims == materialGroupClaims else { return false }
        // 保留理由の出たグループも表示する。実行可能な場合は本体と版の一覧が完全一致する。
        var expected: [TrashTarget: URL] = [:]
        for entry in entries {
            if library != .works { expected[.asset(library, entry.id)] = entry.body }
            else if let active = entry.active {
                for version in scope == .wholeWork ? entry.versions : [active] {
                    expected[.version(work: entry.id, version: version.id)] = version.file
                }
            } else { expected[.candidate(entry.id)] = entry.body }
        }
        var seen = Set<TrashTarget>()
        for group in plan.groups {
            if case .work(let id) = group.target {
                guard scope == .wholeWork && entries.contains(where: { $0.id == id && $0.registered }) else { return false }
                continue
            }
            if let body = expected[group.target] {
                guard group.entries.first(where: { $0.role == .body })?.file == body else { return false }
                seen.insert(group.target)
            } else {
                // 未復元の非表示版も、作品全体の保留理由としてのみ確認画面に出す。
                guard !plan.canExecute, scope == .wholeWork, case .version(let work, _) = group.target,
                      entries.contains(where: { $0.id == work && $0.registered }) else { return false }
            }
        }
        return !plan.canExecute || seen == Set(expected.keys)
    }
}

/// 実行結果は再走査の成功・失敗と分ける。移動済みの受領証を失わない。
public struct TrashRefresh: Sendable {
    public let result: TrashResult
    public let scan: ScanResult?
    public let refreshError: String?
}

extension Catalog {
    public func executeTrashAndScan(_ plan: TrashPlan, in library: Library, confirmed: Bool = false) async throws -> TrashRefresh {
        try await executeTrashAndScan(plan, in: library, confirmed: confirmed, move: TrashMoveOutcome.system)
    }

    func executeTrashAndScan(_ plan: TrashPlan, in library: Library, confirmed: Bool,
                             move: @Sendable (URL) -> TrashMoveOutcome) async throws -> TrashRefresh {
        guard plan.targets.allSatisfy({ target in
            switch target {
            case .asset(let area, _): area == library && library != .works
            case .version, .work, .candidate: library == .works
            }
        }) else {
            let result = TrashResult(outcome: .blocked,
                files: plan.files.map { TrashFileResult(file: $0, status: .unprocessed) },
                issues: [TrashIssue(nil, "移動対象の画面が変わりました。")])
            return TrashRefresh(result: result, scan: nil, refreshError: nil)
        }
        let result = try executeTrash(plan, confirmed: confirmed, move: move)
        guard confirmed, result.outcome != .cancelled else { return TrashRefresh(result: result, scan: nil, refreshError: nil) }
        // 移動前に確定した同一性の記録が残るため、受領証の保存失敗後も安全に再走査できる。
        let warning = result.recordingFailed
            ? "移動先の記録を保存できませんでした。元の原本の同一性を確認できるまで復元待ちとして保持します。"
            : nil
        do { return TrashRefresh(result: result, scan: try await scan(library), refreshError: warning) }
        catch {
            return TrashRefresh(result: result, scan: nil, refreshError: "再読み込みに失敗しました。接続を確認して再読み込みしてください。")
        }
    }
}

public extension TrashResult {
    /// 再走査が失敗しても、移動を実際に確認した本体だけは既存の表示から外せる。
    func movedAssetIDs(in plan: TrashPlan) -> Set<Int64> {
        let movedPaths = Set(moved.map { $0.original.file.path })
        return Set(plan.groups.compactMap { group in
            guard let body = group.entries.first(where: { $0.role == .body }),
                  movedPaths.contains(body.file.path) else { return nil }
            return group.target.markerAsset
        })
    }
}
