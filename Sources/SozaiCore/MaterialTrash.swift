import Foundation

/// 一覧の表示中の選択だけを保存する。確認が表示されるまで・確定前に選択が変わったら使い直す。
public struct MaterialTrashSelection: Equatable, Sendable {
    public let library: Library
    private let entries: [Entry]

    private struct Entry: Equatable, Sendable {
        let id: Int64
        let file: URL
    }

    public init?(library: Library, selection: AssetSelection, visible: [Asset]) {
        guard library == .materials || library == .footage else { return nil }
        let items = selection.items(in: visible)
        guard !items.isEmpty, items.allSatisfy({ $0.library == library }) else { return nil }
        self.library = library
        entries = items.map { Entry(id: $0.id, file: $0.file) }
    }

    public var targets: [TrashTarget] { entries.map { .asset(library, $0.id) } }

    public func matchesPlan(_ plan: TrashPlan) -> Bool {
        guard plan.targets == targets else { return false }
        // 保留理由の出たグループも表示するが、別の本体を確認画面に混ぜない。
        return plan.groups.allSatisfy { group in
            guard case .asset(let area, let id) = group.target, library == area,
                  let entry = entries.first(where: { $0.id == id }) else { return false }
            return group.entries.first(where: { $0.role == .body })?.file == entry.file
        } && (!plan.canExecute || plan.groups.count == entries.count)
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
        // 保存失敗の直後は、同名の別原本を古い ID に結び付けるおそれがあるため自動再走査しない。
        guard !result.recordingFailed else {
            return TrashRefresh(result: result, scan: nil,
                refreshError: "移動の記録を保存できず再読み込みを保留しました。移動済みの原本を Finder で確認してください。")
        }
        do { return TrashRefresh(result: result, scan: try await scan(library), refreshError: nil) }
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
            guard case .asset(_, let id) = group.target,
                  let body = group.entries.first(where: { $0.role == .body }),
                  movedPaths.contains(body.file.path) else { return nil }
            return id
        })
    }
}
