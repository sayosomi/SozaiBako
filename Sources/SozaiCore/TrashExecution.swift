import Darwin
import Foundation
import SQLite3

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
                      afterPublication: @Sendable () -> Void = {},
                      move: @Sendable (URL) -> TrashMoveOutcome) throws -> TrashResult {
        var results = plan.files.map { TrashFileResult(file: $0, status: .unprocessed) }
        guard confirmed else { return TrashResult(outcome: .cancelled, files: results, issues: []) }
        guard plan.authority == trashAuthority, plan.canExecute else {
            return TrashResult(outcome: .blocked, files: results,
                issues: plan.issues.isEmpty ? [TrashIssue(nil, "確認済みの移動対象がありません。")] : plan.issues)
        }
        // 各受領証を確定する間も同じ台帳への別の移動・復元は開始させない。
        guard let lease = acquireTrashOperationLease() else {
            return TrashResult(outcome: .blocked, files: results,
                issues: [TrashIssue(nil, "他の移動・復元操作中か、台帳の保存場所が変わっています。")])
        }
        defer { releaseTrashOperationLease(lease) }
        try db.execute("BEGIN IMMEDIATE")
        defer { try? db.execute("ROLLBACK") }
        // 台帳・選択範囲・親の実体・候補・すべての原本を再確認してから最初の移動へ。
        var references = Set<TrashOwnershipReference>()
        let current = try buildTrashPlan(plan.targets, references: &references, materialGroupClaims: plan.materialGroupClaims)
        guard current == plan else {
            return TrashResult(outcome: .blocked, files: results,
                issues: current.issues + [TrashIssue(nil, "対象または関連が変わりました。再確認してください。")])
        }
        // 移動前の同一性を別の確定済みトランザクションに保存する。移動中の異常終了や
        // 受領証の保存失敗後でも、別の原本に旧 ID を渡さない。
        let operation = UUID().uuidString
        let dataVersion = try trashLedgerDataVersion()
        let previousAttempt = try lastTrashAttempt()
        var attemptCommitted = false
        do {
            let intentCount = try recordTrashIntent(plan, operation: operation)
            if intentCount > 0 {
                try setLastTrashAttempt(operation)
                try db.execute("COMMIT")
                attemptCommitted = true
                try db.execute("BEGIN IMMEDIATE")
                // 確定→再ロックの間に他の接続が走査した場合、意図が消えていれば停止。
                // 意図が残った場合も他の台帳・原本の変化をすべて再照合する。
                references.removeAll()
                guard trashLedgerMatches(fd: lease), try trashLedgerDataVersion() == dataVersion,
                      try lastTrashAttempt() == operation,
                      try trashMarkers().filter({ $0.operation == operation }).count == intentCount,
                      try buildTrashPlan(plan.targets, references: &references, ignoringIntent: operation, materialGroupClaims: plan.materialGroupClaims) == plan
                else {
                    try? recoverLastTrashFinalization(operation, previousAttempt: previousAttempt, entries: [])
                    return TrashResult(outcome: .blocked, files: results,
                        issues: [TrashIssue(nil, "対象または移動前の記録が変わりました。再確認してください。")])
                }
            }
        } catch {
            if attemptCommitted { try? recoverLastTrashFinalization(operation, previousAttempt: previousAttempt, entries: []) }
            return TrashResult(outcome: .blocked, files: results,
                issues: [TrashIssue(nil, "移動前の原本の記録を確定できませんでした。ファイルは移動していません。")])
        }
        let selected = Set(plan.groups.map(\.target))
        let unselected = references.filter { reference in
            reference.target.map { !selected.contains($0) } ?? true
        }.sorted { $0.file.path < $1.file.path }
        var failures: [TrashIssue] = []
        var recordingFailed = false
        var uncertainMove = false
        var publishedCount = 0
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
                // OS が返した別の通常ファイルの実体が一致していれば、元の原本は移動済み。
                // 元の場所が別ファイル等で占有されても、この受領証を失わず、残りは止める。
                let changedSource = !TrashFileIdentity.missing(source.file) || !source.parentsMatch()
                if changedSource {
                    failures.append(TrashIssue(source.file, "原本は移動済みですが、元の場所が変わりました。"))
                }
                if let error = outcome.error { failures.append(TrashIssue(source.file, error)) }
                do {
                    // 個々の成功をその次のファイル操作より先に永続化する。
                    // 異常終了しても同じ操作の確認済み部分だけが復元対象になる。
                    try recordTrash(receipt, groups: plan.groups, operation: operation)
                    let entries = plan.restoreEntries(from: results)
                    try storeLastTrashBatch(TrashRestoreBatch(operation: operation, entries: entries))
                    try db.execute("COMMIT")
                    publishedCount = entries.count
                    afterPublication()
                    try db.execute("BEGIN IMMEDIATE")
                    guard trashLedgerMatches(fd: lease), try lastTrashAttempt() == operation else {
                        throw CatalogError.invalidRow
                    }
                    // 自身の COMMIT は data_version を進めない。別接続の書き込みは
                    // 組や共有の判断を変え得るので、残りの原本を移さず停止する。
                    if !changedSource && outcome.error == nil && index + 1 < plan.identities.count,
                       try trashLedgerDataVersion() != dataVersion {
                        failures.append(TrashIssue(nil, "途中で台帳が変わりました。残りを改めて確認してください。"))
                        break
                    }
                } catch {
                    recordingFailed = true
                    failures.append(TrashIssue(source.file, "移動済みですが、台帳の記録を確定または再確認できませんでした。"))
                }
                if changedSource || outcome.error != nil || recordingFailed { break }
            } else {
                let problem = outcome.error ?? "ゴミ箱への実際の移動先または原本の同一性を確認できません。"
                results[index] = TrashFileResult(file: source.file,
                    status: .failed(message: problem, reportedDestination: outcome.destination))
                failures.append(TrashIssue(source.file, problem))
                // OS の返した場所が不明でも、原本が元にあると確認できれば全件失敗。
                // 原本の行方も不明なら古い別操作を直前の復元として提供しない。
                uncertainMove = !source.matchesCurrent()
                break
            }
        }
        let entries = plan.restoreEntries(from: results)
        // 最終の受領証と直前操作の対象を同じ transaction で確定する。台帳側の失敗後も
        // 実移動の受領証が判明していれば、別取引で直前操作を確定して古い操作を出さない。
        if entries.isEmpty && uncertainMove {
            failures.append(TrashIssue(nil, "原本の移動結果が未確認です。Finder で確認してください。過去の別操作への復元は保留します。"))
            return TrashResult(outcome: .failed, files: results, issues: failures, recordingFailed: recordingFailed)
        }
        let published = !entries.isEmpty && publishedCount == entries.count
        do {
            guard trashLedgerMatches(fd: lease) else { throw CatalogError.invalidRow }
            if sqlite3_get_autocommit(db.handle) != 0 {
                try recoverLastTrashFinalization(operation, previousAttempt: previousAttempt, entries: entries, published: published)
            } else {
                try finalizeLastTrash(operation, previousAttempt: previousAttempt, entries: entries, published: published)
                try db.execute("COMMIT")
            }
        } catch {
            do {
                guard trashLedgerMatches(fd: lease) else { throw CatalogError.invalidRow }
                try recoverLastTrashFinalization(operation, previousAttempt: previousAttempt, entries: entries, published: published)
            }
            catch {
                recordingFailed = true
                failures.append(TrashIssue(nil, "直前の移動結果を保存できませんでした。過去の別操作への復元は保留します。"))
            }
            if !entries.isEmpty {
                recordingFailed = true
                failures.append(TrashIssue(nil, "移動の記録を台帳に確定できませんでした。"))
            }
        }
        return TrashResult(outcome: failures.isEmpty ? .completed : .failed, files: results, issues: failures,
                           recordingFailed: recordingFailed)
    }
}
