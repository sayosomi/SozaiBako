import Darwin
import Foundation

public enum TrashRestoreAvailability: Equatable, Sendable {
    case ready
    case alreadyRestored
    case blocked(String)
}

public struct TrashRestoreItem: Equatable, Sendable {
    public let entry: TrashRestoreEntry
    public let availability: TrashRestoreAvailability
    let request: TrashRestoreMove?
}

public struct TrashRestorePlan: Equatable, Sendable {
    let authority: UUID
    let batch: TrashRestoreBatch
    public let items: [TrashRestoreItem]

    public var canMove: Bool {
        !items.contains { if case .blocked = $0.availability { true } else { false } }
            && items.contains { $0.availability == .ready }
    }
    public var canExecute: Bool { canMove || items.contains { $0.availability == .alreadyRestored } }
}

public enum TrashRestoreStatus: Equatable, Sendable {
    case restored
    case alreadyRestored
    case failed(String)
    case unprocessed
}

public struct TrashRestoreFileResult: Equatable, Sendable {
    public let entry: TrashRestoreEntry
    public let status: TrashRestoreStatus
}

public struct TrashRestoreResult: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable { case cancelled, blocked, completed, failed }
    public let outcome: Outcome
    public let files: [TrashRestoreFileResult]
    public let issues: [TrashIssue]
    public let recordingFailed: Bool
    public var restoredCount: Int { files.filter { $0.status == .restored || $0.status == .alreadyRestored }.count }
}

public struct TrashRestoreRefresh: Sendable {
    public let result: TrashRestoreResult
    public let scans: [Library: ScanResult]
    public let refreshErrors: [Library]
}

/// 置き換え可能な操作はこの確定済みの原本・親の移動だけ。別の名前やコピーを推測しない。
struct TrashRestoreMove: Equatable, Sendable {
    let source: TrashFileIdentity
    let original: TrashFileIdentity
    let originalParent: TrashObjectIdentity
    let sourceParent: TrashObjectIdentity

    func matchesCurrent() -> Bool {
        source.matchesCurrent(requireWritableParent: true)
            && (try? source.currentParent()) == sourceParent
            && (try? original.currentParent()) == originalParent
            && originalParent.device == source.object.device
            && TrashFileIdentity.missing(original.file)
            && access(original.file.deletingLastPathComponent().path, W_OK | X_OK) == 0
    }

    /// 親ディレクトリの fd を固定し、通常ファイルの現在の証拠を再確認してから、
    /// macOS の上書き禁止 rename を一回だけ実行する。EXDEV 等でもコピー・削除しない。
    func moveExclusively() -> String? {
        guard matchesCurrent() else { return "原本または復元先が変わりました。" }
        let from = open(source.file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard from >= 0 else { return "ゴミ箱の保存場所を確認できません。" }
        defer { close(from) }
        let to = open(original.file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard to >= 0 else { return "復元先の保存場所を確認できません。" }
        defer { close(to) }
        var fromParent = stat(), toParent = stat(), value = stat(), occupied = stat()
        let fromName = source.file.lastPathComponent, toName = original.file.lastPathComponent
        guard fstat(from, &fromParent) == 0, TrashObjectIdentity(fromParent) == sourceParent,
              fstat(to, &toParent) == 0, TrashObjectIdentity(toParent) == originalParent,
              fstatat(from, fromName, &value, AT_SYMLINK_NOFOLLOW) == 0, source.matchesDescriptorStat(value),
              fstatat(to, toName, &occupied, AT_SYMLINK_NOFOLLOW) != 0, errno == ENOENT,
              matchesCurrent()
        else { return "原本または復元先が変わりました。" }
        // 非協調プロセスのファイル名の置換と、パスベースの OS 操作を一つの原子操作にはできない。
        // fd で親の実体を固定し、原本の直前・直後照合と RENAME_EXCL を共に用いて保守的に停止する。
        return Self.exclusiveRename(from: from, name: fromName, to: to, name: toName)
    }

    /// この最終操作自体もカーネルが上書きを拒否する。照合と rename の間に別原本が現れても保護する。
    static func exclusiveRename(from: Int32, name fromName: String, to: Int32, name toName: String) -> String? {
        guard renameatx_np(from, fromName, to, toName, UInt32(RENAME_EXCL)) == 0 else {
            return String(cString: strerror(errno))
        }
        return nil
    }
}

extension Catalog {
    private func checkRestore(_ entry: TrashRestoreEntry) -> TrashRestoreItem {
        let receipt = entry.receipt
        func blocked(_ reason: String) -> TrashRestoreItem {
            TrashRestoreItem(entry: entry, availability: .blocked(reason), request: nil)
        }
        guard receipt.original.file.path != receipt.destination.file.path,
              receipt.original.samePersistedOriginal(as: receipt.destination) else {
            return blocked("移動時の原本の同一性を確認できません。")
        }
        guard receipt.original.persistedParentsMatch(), let originalParent = try? receipt.original.currentParent() else {
            return blocked("元の保存場所が未接続か、親フォルダ・リンクが変わっています。")
        }
        // Finder で先に戻した場合でも、原本の実体と元の親階層の双方が一致した場合だけ確認済みにする。
        if let original = try? TrashFileIdentity.read(receipt.original.file), receipt.original.matchesRestoredOriginal(original) {
            return TrashRestoreItem(entry: entry, availability: .alreadyRestored, request: nil)
        }
        guard TrashFileIdentity.missing(receipt.original.file) else {
            return blocked("元の場所には別ファイルまたはリンクがあります。上書きしません。")
        }
        guard access(receipt.original.file.deletingLastPathComponent().path, W_OK | X_OK) == 0 else {
            return blocked("元の保存場所に書き込めません。")
        }
        guard receipt.destination.persistedParentsMatch(),
              let source = try? TrashFileIdentity.read(receipt.destination.file, requireWritableParent: true),
              receipt.destination.samePersistedLocation(as: source),
              source.samePersistedOriginal(as: receipt.original),
              let sourceParent = try? source.currentParent() else {
            return blocked("ゴミ箱に移した原本がないか、保存場所・実体が変わっています。")
        }
        guard originalParent.device == source.object.device else {
            return blocked("元の保存場所とゴミ箱のボリュームが一致しません。")
        }
        return TrashRestoreItem(entry: entry, availability: .ready,
            request: TrashRestoreMove(source: source, original: receipt.original, originalParent: originalParent, sourceParent: sourceParent))
    }

    public func prepareTrashRestore() throws -> TrashRestorePlan? {
        guard let lease = acquireTrashOperationLease() else { return nil }
        defer { releaseTrashOperationLease(lease) }
        try db.execute("BEGIN")
        defer { try? db.execute("ROLLBACK") }
        guard let batch = try lastTrashRestoreBatch() else { return nil }
        return TrashRestorePlan(authority: trashAuthority, batch: batch, items: batch.entries.map(checkRestore))
    }

    public func executeTrashRestore(_ plan: TrashRestorePlan, confirmed: Bool = false) throws -> TrashRestoreResult {
        try executeTrashRestore(plan, confirmed: confirmed) { $0.moveExclusively() }
    }

    func executeTrashRestore(_ plan: TrashRestorePlan, confirmed: Bool,
                             move: @Sendable (TrashRestoreMove) -> String?) throws -> TrashRestoreResult {
        var results = plan.items.map { TrashRestoreFileResult(entry: $0.entry, status: .unprocessed) }
        guard confirmed else { return TrashRestoreResult(outcome: .cancelled, files: results, issues: [], recordingFailed: false) }
        guard let lease = acquireTrashOperationLease() else {
            return TrashRestoreResult(outcome: .blocked, files: results,
                issues: [TrashIssue(nil, "他の移動・復元操作中か、台帳の保存場所が変わっています。")], recordingFailed: false)
        }
        defer { releaseTrashOperationLease(lease) }
        try db.execute("BEGIN IMMEDIATE")
        defer { try? db.execute("ROLLBACK") }
        guard plan.authority == trashAuthority, try lastTrashRestoreBatch() == plan.batch,
              plan.batch.entries.map(checkRestore) == plan.items else {
            return TrashRestoreResult(outcome: .blocked, files: results,
                issues: [TrashIssue(nil, "直前の移動または保存場所が変わりました。再確認してください。")], recordingFailed: false)
        }

        var issues: [TrashIssue] = []
        var consumed = Set<String>()
        for index in plan.items.indices {
            let item = plan.items[index], receipt = item.entry.receipt
            switch item.availability {
            case .alreadyRestored:
                if let actual = try? TrashFileIdentity.read(receipt.original.file), receipt.original.matchesRestoredOriginal(actual) {
                    results[index] = TrashRestoreFileResult(entry: item.entry, status: .alreadyRestored)
                    consumed.insert(receipt.original.file.path)
                } else {
                    let message = "手動で戻した原本が変わりました。"
                    issues.append(TrashIssue(receipt.original.file, message))
                    results[index] = TrashRestoreFileResult(entry: item.entry, status: .failed(message))
                }
            case .blocked(let message):
                issues.append(TrashIssue(receipt.original.file, message))
                results[index] = TrashRestoreFileResult(entry: item.entry, status: .failed(message))
            case .ready: break
            }
        }
        // 既知の衝突が一つでもあるなら新しい移動は始めない。
        let initiallyBlocked = !issues.isEmpty
        if !initiallyBlocked {
            for index in plan.items.indices where plan.items[index].availability == .ready {
                let item = plan.items[index], receipt = item.entry.receipt
                // 途中の変化でも残りを止める。既に戻した原本を再び移動しない。
                let changed = plan.items.indices.first { other in
                    let candidate = plan.items[other]
                    let proof = candidate.entry.receipt.original
                    if consumed.contains(proof.file.path) {
                        guard let actual = try? TrashFileIdentity.read(proof.file) else { return true }
                        return !proof.matchesRestoredOriginal(actual)
                    }
                    return candidate.request?.matchesCurrent() != true
                }
                if let changed {
                    let altered = plan.items[changed].entry
                    let message = "ゴミ箱の原本または復元先が変わりました。"
                    issues.append(TrashIssue(altered.receipt.original.file, message))
                    results[changed] = TrashRestoreFileResult(entry: altered, status: .failed(message))
                    consumed.remove(altered.receipt.original.file.path)
                    break
                }
                guard let request = item.request else { break }
                let error = move(request)
                if let actual = try? TrashFileIdentity.read(receipt.original.file), receipt.original.matchesRestoredOriginal(actual),
                   (try? TrashFileIdentity.read(receipt.destination.file)).map({ receipt.destination.samePersistedOriginal(as: $0) }) != true {
                    results[index] = TrashRestoreFileResult(entry: item.entry, status: .restored)
                    consumed.insert(receipt.original.file.path)
                    if let error { issues.append(TrashIssue(receipt.original.file, error)) }
                    if !TrashFileIdentity.missing(receipt.destination.file) || !receipt.original.persistedParentsMatch() {
                        issues.append(TrashIssue(receipt.original.file, "原本は戻りましたが、保存場所が変わりました。"))
                    }
                    if !issues.isEmpty { break }
                } else {
                    let message = error ?? "元の場所に戻った原本の同一性を確認できません。"
                    issues.append(TrashIssue(receipt.original.file, message))
                    results[index] = TrashRestoreFileResult(entry: item.entry, status: .failed(message))
                    break
                }
            }
        }

        // 途中で先に戻した原本の親が置換された場合も、古い記録を消費しない。
        for index in plan.items.indices {
            let entry = plan.items[index].entry, original = entry.receipt.original
            guard consumed.contains(original.file.path) else { continue }
            if let actual = try? TrashFileIdentity.read(original.file), original.matchesRestoredOriginal(actual) { continue }
            consumed.remove(original.file.path)
            let message = "復元を確認した元の原本または親フォルダが変わりました。"
            issues.append(TrashIssue(original.file, message))
            results[index] = TrashRestoreFileResult(entry: entry, status: .failed(message))
        }
        var recordingFailed = false
        if !consumed.isEmpty {
            do {
                try storeLastTrashBatch(TrashRestoreBatch(operation: plan.batch.operation,
                    entries: plan.batch.entries.filter { !consumed.contains($0.receipt.original.file.path) }))
                try db.execute("COMMIT")
            } catch {
                recordingFailed = true
                issues.append(TrashIssue(nil, "復元結果を保存できません。再読み込みで元の原本を再確認します。"))
            }
        }
        return TrashRestoreResult(outcome: issues.isEmpty ? .completed : initiallyBlocked ? .blocked : .failed,
                                  files: results, issues: issues, recordingFailed: recordingFailed)
    }

    public func restoreTrashAndScan(_ plan: TrashRestorePlan, confirmed: Bool = false) async throws -> TrashRestoreRefresh {
        try await restoreTrashAndScan(plan, confirmed: confirmed) { $0.moveExclusively() }
    }

    func restoreTrashAndScan(_ plan: TrashRestorePlan, confirmed: Bool,
                             move: @Sendable (TrashRestoreMove) -> String?) async throws -> TrashRestoreRefresh {
        let result = try executeTrashRestore(plan, confirmed: confirmed, move: move)
        var scans: [Library: ScanResult] = [:], errors: [Library] = []
        if confirmed && result.outcome != .cancelled {
            let libraries = Set(plan.batch.entries.flatMap(\.libraries))
            for area in Library.allCases where libraries.contains(area) {
                do { scans[area] = try await scan(area) }
                catch { errors.append(area) }
            }
        }
        return TrashRestoreRefresh(result: result, scans: scans, refreshErrors: errors)
    }
}
