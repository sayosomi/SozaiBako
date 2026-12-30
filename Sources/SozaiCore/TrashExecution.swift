import Foundation

/// OS の結果をそのまま渡す。エラーと移動先が同時に返った場合も実体を照合する。
struct TrashMoveOutcome: Sendable {
    let destination: URL?
    let error: String?

    static func system(_ file: URL) -> Self {
        var destination: NSURL?
        do {
            try FileManager.default.trashItem(at: file, resultingItemURL: &destination)
            return Self(destination: destination as URL?, error: nil)
        } catch {
            return Self(destination: destination as URL?, error: error.localizedDescription)
        }
    }
}

extension Catalog {
    /// キャンセル時は台帳も原本も照合し直さない。実行には確認した計画が必要。
    public func executeTrash(_ plan: TrashPlan, confirmed: Bool = false) throws -> TrashResult {
        try executeTrash(plan, confirmed: confirmed, move: TrashMoveOutcome.system)
    }

    /// 差し替え可能なのはファイル操作だけ。確認・同一性・結果の判定は本番と同じ経路。
    func executeTrash(_ plan: TrashPlan, confirmed: Bool,
                      move: @Sendable (URL) -> TrashMoveOutcome) throws -> TrashResult {
        var results = plan.files.map { TrashFileResult(file: $0, status: .unprocessed) }
        guard confirmed else { return TrashResult(outcome: .cancelled, files: results, issues: []) }
        guard plan.authority == trashAuthority, plan.canExecute else {
            return TrashResult(outcome: .blocked, files: results,
                issues: plan.issues.isEmpty ? [TrashIssue(nil, "確認済みの移動対象がありません。")] : plan.issues)
        }
        // 台帳の確認中・移動中は他の接続からも関連を変更させない。台帳への書き込みは行わない。
        try db.execute("BEGIN IMMEDIATE")
        defer { try? db.execute("ROLLBACK") }
        // 台帳・選択範囲・親の実体・候補・すべての原本を再確認してから最初の移動へ。
        let current = try buildTrashPlan(plan.targets)
        guard current == plan else {
            return TrashResult(outcome: .blocked, files: results,
                issues: current.issues + [TrashIssue(nil, "対象または関連が変わりました。再確認してください。")])
        }
        var failures: [TrashIssue] = []
        var movedPaths = Set<String>()
        for index in plan.identities.indices {
            guard (try? folders()) == plan.folders else {
                failures.append(TrashIssue(nil, "管理フォルダが変わりました。"))
                break
            }
            // 先に移した原本だけを差し引いた同階層の候補集合が変わっていないかも確認。
            if let changed = plan.neighborhoods.first(where: { !$0.matches(folders: plan.folders, removing: movedPaths) }) {
                failures.append(TrashIssue(changed.anchor, "付属の周囲の候補が変わりました。"))
                break
            }
            // 前の操作中に別の原本が差し替わっても、残りを移動しない。
            if let changed = plan.identities[index...].first(where: { !$0.matchesCurrent(requireWritableParent: true) }) {
                let problem = "原本または保存場所が変わりました。"
                failures.append(TrashIssue(changed.file, problem))
                if let invalid = results.firstIndex(where: { $0.file == changed.file }) {
                    results[invalid] = TrashFileResult(file: changed.file, status: .failed(message: problem, reportedDestination: nil))
                }
                break
            }
            let source = plan.identities[index]
            // OS のパスベースのゴミ箱 API 直前にも、当該原本と親階層の同一性を確認する。
            guard source.matchesCurrent(requireWritableParent: true) else {
                let problem = "原本または保存場所が変わりました。"
                failures.append(TrashIssue(source.file, problem))
                results[index] = TrashFileResult(file: source.file, status: .failed(message: problem, reportedDestination: nil))
                break
            }
            let outcome = move(source.file)
            if let destination = outcome.destination,
               destination.path != source.file.path,
               let moved = try? TrashFileIdentity.read(destination),
               source.sameOriginal(as: moved), TrashFileIdentity.missing(source.file) {
                results[index] = TrashFileResult(file: source.file, status: .moved(TrashReceipt(original: source, destination: moved)))
                movedPaths.insert(source.file.path)
                if let error = outcome.error {
                    failures.append(TrashIssue(source.file, error))
                    break
                }
            } else {
                let problem = outcome.error ?? "ゴミ箱への実際の移動先または原本の同一性を確認できません。"
                results[index] = TrashFileResult(file: source.file,
                    status: .failed(message: problem, reportedDestination: outcome.destination))
                failures.append(TrashIssue(source.file, problem))
                break
            }
        }
        return TrashResult(outcome: failures.isEmpty ? .completed : .failed, files: results, issues: failures)
    }
}
