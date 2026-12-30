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
        // 台帳の確認中・移動中は他の接続からも関連を変更させない。移動を確認した原本の印だけ保存する。
        try db.execute("BEGIN IMMEDIATE")
        defer { try? db.execute("ROLLBACK") }
        // 台帳・選択範囲・親の実体・候補・すべての原本を再確認してから最初の移動へ。
        var references = Set<TrashOwnershipReference>()
        let current = try buildTrashPlan(plan.targets, references: &references)
        guard current == plan else {
            return TrashResult(outcome: .blocked, files: results,
                issues: current.issues + [TrashIssue(nil, "対象または関連が変わりました。再確認してください。")])
        }
        // 移動前の同一性を別の確定済みトランザクションに保存する。移動中の異常終了や
        // 受領証の保存失敗後でも、別の原本に旧 ID を渡さない。
        let operation = UUID().uuidString
        do {
            let intentCount = try recordTrashIntent(plan, operation: operation)
            if intentCount > 0 {
                try db.execute("COMMIT")
                try db.execute("BEGIN IMMEDIATE")
                // 確定→再ロックの間に他の接続が走査した場合、意図が消えていれば停止。
                // 意図が残った場合も他の台帳・原本の変化をすべて再照合する。
                references.removeAll()
                guard try trashMarkers().filter({ $0.operation == operation }).count == intentCount,
                      try buildTrashPlan(plan.targets, references: &references, ignoringIntent: operation) == plan
                else {
                    return TrashResult(outcome: .blocked, files: results,
                        issues: [TrashIssue(nil, "対象または移動前の記録が変わりました。再確認してください。")])
                }
            }
        } catch {
            return TrashResult(outcome: .blocked, files: results,
                issues: [TrashIssue(nil, "移動前の原本の記録を確定できませんでした。ファイルは移動していません。")])
        }
        let selected = Set(plan.groups.map(\.target))
        let unselected = references.filter { reference in
            reference.target.map { !selected.contains($0) } ?? true
        }.sorted { $0.file.path < $1.file.path }
        var failures: [TrashIssue] = []
        var recordingFailed = false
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
            // 台帳が固定でも、選択外の古い参照先を外部でリンクに替えられる。
            // 残っている全原本について、次の移動直前に実体の共有を再照合する。
            let remaining = Dictionary(plan.identities[index...].map { ($0.object, $0.file) }, uniquingKeysWith: { first, _ in first })
            if let conflict = unselected.lazy.compactMap({ $0.conflict(with: remaining) }).first {
                failures.append(conflict)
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
               source.sameOriginal(as: moved),
               (try? TrashFileIdentity.read(source.file)).map({ source.sameOriginal(as: $0) }) != true {
                let receipt = TrashReceipt(original: source, destination: moved)
                results[index] = TrashFileResult(file: source.file, status: .moved(receipt))
                movedPaths.insert(source.file.path)
                do { try recordTrash(receipt, groups: plan.groups, operation: operation) }
                catch {
                    recordingFailed = true
                    failures.append(TrashIssue(source.file, "移動済みですが、台帳に移動の記録を保存できませんでした。"))
                }
                // OS が返した別の通常ファイルの実体が一致していれば、元の原本は移動済み。
                // 元の場所が別ファイル等で占有されても、この受領証を失わず、残りは止める。
                let changedSource = !TrashFileIdentity.missing(source.file) || !source.parentsMatch()
                if changedSource {
                    failures.append(TrashIssue(source.file, "原本は移動済みですが、元の場所が変わりました。"))
                }
                if let error = outcome.error { failures.append(TrashIssue(source.file, error)) }
                if changedSource || outcome.error != nil || recordingFailed { break }
            } else {
                let problem = outcome.error ?? "ゴミ箱への実際の移動先または原本の同一性を確認できません。"
                results[index] = TrashFileResult(file: source.file,
                    status: .failed(message: problem, reportedDestination: outcome.destination))
                failures.append(TrashIssue(source.file, problem))
                break
            }
        }
        // ファイル操作済みの受領証は台帳保存が失敗しても結果から失わない。
        if !movedPaths.isEmpty {
            do { try db.execute("COMMIT") }
            catch {
                recordingFailed = true
                failures.append(TrashIssue(nil, "移動の記録を台帳に確定できませんでした。"))
            }
        }
        return TrashResult(outcome: failures.isEmpty ? .completed : .failed, files: results, issues: failures,
                           recordingFailed: recordingFailed)
    }
}
