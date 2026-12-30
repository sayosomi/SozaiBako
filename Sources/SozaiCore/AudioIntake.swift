import Darwin
import Foundation

public struct AudioIntakePreview: Equatable, Sendable {
    public let body: URL
    public let relations: [CompanionRelation]
    let stamps: [ExportStamp]

    public var candidates: [URL] { relations.flatMap(\.candidates) }
    public var companions: [URL] { relations.compactMap(\.file) }
    public var needsReview: Bool { relations.contains { $0.needsReview } }
    public var fileCount: Int { 1 + companions.count }
}

public struct IntakeEntry: Sendable {
    public let original: URL
    public let audio: AudioIntakePreview?
    public let problem: IntakeError?
}

extension Catalog {
    /// 選択元の同階層のみ確認する。選択されていない WAV も共有候補を持てる。
    private func audioPreview(_ source: URL, folders: LibraryFolders) throws -> AudioIntakePreview {
        let parent = source.deletingLastPathComponent()
        var ancestor = parent
        while true {
            let values = try ancestor.resourceValues(forKeys: [.isPackageKey])
            guard values.isPackage != true else { throw IntakeError.unsupported }
            let next = ancestor.deletingLastPathComponent()
            if next.path == ancestor.path { break }
            ancestor = next
        }
        let scope = LibraryFolders(paths: [.materials: parent.path])
        let inventory = Inventory.readSiblings(of: source, in: .materials, folders: scope)
        guard inventory.state == .ready else { throw IntakeError.changed }
        let policy = CompanionPolicy.audio
        let bodies = Dictionary(uniqueKeysWithValues: inventory.files.filter {
            policy.canShareCandidates(source, $0) && folders.owner(of: $0.path) == nil
        }.map { ($0.path, $0) })
        guard bodies[source.path] != nil else { throw IntakeError.changed }
        let relations = policy.resolve(bodies: bodies, files: inventory.companionFiles.filter {
            folders.owner(of: $0.path) == nil
        }, choices: [:])[source.path] ?? []
        let stamps = try ([source] + relations.flatMap(\.candidates)).map(ExportStamp.init)
        return AudioIntakePreview(body: source, relations: relations, stamps: stamps)
    }

    /// ＋とドロップの共通処理。実ファイルの同時選択と、付属として認識した選択を重複させない。
    public func prepareIntake(_ originals: [URL]) throws -> [IntakeEntry] {
        let folders = try folders()
        var seen = Set<String>(), entries: [IntakeEntry] = [], absorbed = Set<String>()
        var managedBodies: [URL] = [], selectedCompanions: [URL] = []
        for original in originals {
            try Task.checkCancellation()
            do {
                let source = try IntakeSource(original, allowCompanion: true)
                guard seen.insert(source.file.path).inserted else { continue }
                let owner = folders.owner(of: source.file.path)
                if !source.directory, CompanionPolicy.audio.acceptsBody(source.file) {
                    if owner == nil {
                        let preview = try audioPreview(source.file, folders: folders)
                        absorbed.formUnion(preview.candidates.map(\.path))
                        entries.append(IntakeEntry(original: original, audio: preview, problem: nil))
                        continue
                    } else if owner == .materials { managedBodies.append(source.file) }
                } else if !source.directory, CompanionPolicy.audio.acceptsCompanion(source.file) {
                    selectedCompanions.append(source.file)
                }
                entries.append(IntakeEntry(original: original, audio: nil, problem: nil))
            } catch let error as IntakeError {
                entries.append(IntakeEntry(original: original, audio: nil, problem: error))
            } catch {
                entries.append(IntakeEntry(original: original, audio: nil, problem: .changed))
            }
        }
        let policy = CompanionPolicy.audio
        for file in selectedCompanions where folders.owner(of: file.path) == .materials {
            if managedBodies.contains(where: { body in
                policy.roles.contains { policy.matches(body, file: file, role: $0) }
            }) { absorbed.insert(file.path) }
        }
        return entries.filter { entry in
            guard entry.problem == nil, entry.audio == nil,
                  let source = try? IntakeSource(entry.original, allowCompanion: true)
            else { return true }
            return !absorbed.contains(source.file.path)
        }
    }

    public func accept(_ entry: IntakeEntry, includeCompanions: Bool) throws -> IntakeResult {
        if let error = entry.problem { throw error }
        guard let expected = entry.audio else { return try accept(entry.original) }
        let folders = try folders()
        let source = try IntakeSource(entry.original)
        guard folders.owner(of: source.file.path) == nil,
              try audioPreview(source.file, folders: folders) == expected else { throw IntakeError.changed }
        if includeCompanions && expected.needsReview { throw IntakeError.ambiguousCompanions }
        return try acceptAudio(expected, includeCompanions: includeCompanions, folders: folders)
    }

    /// 旧 API から音声だけを取り込む場合も、行き先の付属との誤結合を確認する。
    func acceptAudioOnly(_ source: URL, folders: LibraryFolders) throws -> IntakeResult {
        let preview = try audioPreview(source, folders: folders)
        return try acceptAudio(preview, includeCompanions: false, folders: folders)
    }

    private func acceptAudio(_ preview: AudioIntakePreview, includeCompanions: Bool,
                             folders: LibraryFolders) throws -> IntakeResult {
        let target = try IntakeDestination(folders)
        let sources = (includeCompanions ? preview.companions : []) + [preview.body]
        func prepare() throws -> [IntakeCopyPair] {
            try Task.checkCancellation()
            guard try self.folders() == folders, try audioPreview(preview.body, folders: folders) == preview
            else { throw IntakeError.changed }
            _ = try IntakeDestination(folders)
            let pairs = try sources.map { try target.pair(for: $0) }
            guard Set(pairs.map { target.key($0.final.path) }).count == pairs.count else { throw IntakeError.groupCollision }
            // 音声だけを選び、すでに同じ本体があるなら何も追加しない。
            if !includeCompanions && pairs.allSatisfy(\.existing) { return pairs }
            try verifyAudioDestination(pairs, folders: folders)
            return pairs
        }
        do {
            let pairs = try prepare()
            let copies = pairs.filter { !$0.existing }
            guard !copies.isEmpty else { return .existing }
            return try InboxCopy.publishGroup(copies, beforePublish: {
                guard try prepare() == pairs else { throw IntakeError.changed }
            }, afterPublish: {
                let final = try prepare()
                guard final.allSatisfy(\.existing), final.map(\.final) == pairs.map(\.final)
                else { throw IntakeError.changed }
                try verifyAudioDestination(final, folders: folders)
            }, copying: { source, partial in
                try FileManager.default.copyItem(at: source, to: partial)
            })
        } catch IntakeError.groupCollision { return .collision }
    }

    private func verifyAudioDestination(_ pairs: [IntakeCopyPair], folders: LibraryFolders) throws {
        guard let bodyPair = pairs.last else { throw IntakeError.changed }
        let body = bodyPair.final
        let inventory = Inventory.readSiblings(of: body, in: .materials, folders: folders)
        guard inventory.state == .ready else { throw IntakeError.invalidDestination }
        // 既存パスは通常走査に現れる実ファイル名であることも確かめる。
        // ファイルシステムの大小文字別名や隠し項目を架空の確定候補にしない。
        guard (!bodyPair.existing || inventory.files.contains(body)),
              pairs.dropLast().filter(\.existing).allSatisfy({ inventory.companionFiles.contains($0.final) })
        else { throw IntakeError.groupCollision }
        let policy = CompanionPolicy.audio
        let existingBodies = inventory.files.filter { policy.canShareCandidates(body, $0) }
        let existingFiles = inventory.companionFiles.filter { file in
            policy.roles.contains { policy.matches(body, file: file, role: $0) }
        }
        let wanted = Set(pairs.dropLast().map(\.final))
        let all = Set(existingFiles).union(wanted)
        // 追加によって別の組の付属や、取り込む予定のない同名の付属を混ぜない。
        guard all == wanted, existingBodies.allSatisfy({ $0 == body }) || all.isEmpty
        else { throw IntakeError.groupCollision }
        let stored = try companionRecord(at: body)?.2 ?? []
        let choices = Dictionary(uniqueKeysWithValues: stored.map { ($0.role, $0.choice) })
        let projected = policy.resolve(bodies: [body.path: body], files: Array(all),
                                       choices: [body.path: choices])[body.path] ?? []
        guard projected.allSatisfy({ !$0.needsReview }), Set(projected.compactMap(\.file)) == wanted
        else { throw IntakeError.groupCollision }
    }
}

/// 取り込みの各原本、予約した最終名と、事前検査で一致確認済みの既存ファイル。
struct IntakeCopyPair: Equatable {
    let source: URL
    let final: URL
    let existing: Bool
    let stamp: ExportStamp
}
