import Darwin
import Foundation
import SQLite3

public struct StorageLocations: Sendable {
    public let support: URL
    public let previews: URL

    public init(supportRoot: URL, cacheRoot: URL) {
        support = supportRoot.appending(path: "SozaiCho", directoryHint: .isDirectory)
        previews = cacheRoot.appending(path: "SozaiCho/Previews", directoryHint: .isDirectory)
    }

    public static let standard = StorageLocations(
        supportRoot: .applicationSupportDirectory, cacheRoot: .cachesDirectory
    )
}

public struct Asset: Identifiable, Equatable, Sendable {
    public let id: Int64
    public let library: Library
    public let file: URL
    let filename: String
    let media: MediaType
    public let source: String
    public let note: String
    public internal(set) var favorite: Bool
    public let title: String
    public let tags: String
    public let author: String
    public let acquired: String
    public internal(set) var companions: [CompanionRelation] = []
    public internal(set) var companionInventoryReady = false
    public internal(set) var workFileGroups: [WorkFileGroup] = []
    public internal(set) var workTrashPending: [URL] = []
    public internal(set) var speech: SpeechContent = .notLinked
    var speechBodyStamp: ExportStamp? = nil
    public internal(set) var materialFolder: String? = nil
    public internal(set) var audioProjects: [AudioProject] = []
    public internal(set) var arrival: Arrival? = nil
    public internal(set) var take: TakeInfo? = nil
    public internal(set) var work: WorkInfo? = nil
    public internal(set) var versions: [WorkVersion] = []
    public internal(set) var posting = PostingInfo.empty
    public internal(set) var reviewState = ReviewState.unknown
    public internal(set) var appearances: [AppearanceInWork] = []
    public var displayName: String { work?.name ?? (title.isEmpty ? file.deletingPathExtension().lastPathComponent : title) }
    public var rowTitle: String { work?.name ?? (title.isEmpty ? file.lastPathComponent : title) }
}

public enum CatalogError: Error, Equatable {
    case database(Int32)
    case invalidFile
    case unknownRecord
    case unsupportedVersion
    case invalidRow
}

/// SQLite の接続は Catalog が所有し、actor の外には渡さない。
final class Database {
    let handle: OpaquePointer

    init(file: URL, readOnly: Bool = false) throws {
        var connection: OpaquePointer?
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE
        let status = sqlite3_open_v2(file.path, &connection, flags, nil)
        guard status == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw CatalogError.database(status)
        }
        handle = connection
        sqlite3_busy_timeout(connection, 1500)
    }

    deinit { sqlite3_close(handle) }

    func execute(_ sql: String) throws {
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw CatalogError.database(result) }
    }

    func query<T>(_ sql: String, _ values: [String] = [],
                  row: (OpaquePointer) throws -> T) throws -> [T] {
        var statement: OpaquePointer?
        let status = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard status == SQLITE_OK, let statement else { throw CatalogError.database(status) }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let code = sqlite3_bind_text(statement, Int32(index + 1), value, Int32(value.utf8.count), transient)
            guard code == SQLITE_OK else { throw CatalogError.database(code) }
        }
        var rows: [T] = []
        while true {
            let code = sqlite3_step(statement)
            switch code {
            case SQLITE_ROW: rows.append(try row(statement))
            case SQLITE_DONE: return rows
            default: throw CatalogError.database(code)
            }
        }
    }
}

public actor Catalog {
    let trashAuthority = UUID()
    public nonisolated let locations: StorageLocations
    let db: Database
    let trashLedgerParent: TrashObjectIdentity?
    let trashLedgerFile: TrashObjectIdentity?

    public init(locations: StorageLocations = .standard) throws {
        guard !FileManager.default.fileExists(atPath: locations.support.appending(path: "Restore.json").path),
              !FileManager.default.fileExists(atPath: locations.support.appending(path: "Settings.json").path),
              !FileManager.default.fileExists(atPath: locations.support.appending(path: "Backup.json").path)
        else { throw BackupError.incomplete }
        self.locations = locations
        try FileManager.default.createDirectory(at: locations.support, withIntermediateDirectories: true)
        let ledger = locations.support.appending(path: "Library.sqlite")
        let connection = try Database(file: ledger)
        var directory = stat(), file = stat()
        // 別名や特殊な保存先が検証できなくても、従来の台帳読取までは停止しない。
        // 破壊的な移動だけは同じ台帳の実体が確認できる場合に限定する。
        trashLedgerParent = stat(locations.support.path, &directory) == 0 && directory.st_mode & S_IFMT == S_IFDIR
            ? TrashObjectIdentity(directory) : nil
        trashLedgerFile = lstat(ledger.path, &file) == 0 && file.st_mode & S_IFMT == S_IFREG
            ? TrashObjectIdentity(file) : nil
        // 最後のテーブル作成まで一括で確定。途中で失敗した場合は接続の解放時にロールバックする。
        try connection.execute("BEGIN IMMEDIATE")
        let version = try connection.query("PRAGMA user_version") { sqlite3_column_int($0, 0) }.first
        switch version {
        case 0:
            try connection.execute("""
                CREATE TABLE assets (
                    id INTEGER PRIMARY KEY,
                    area TEXT NOT NULL,
                    path TEXT NOT NULL UNIQUE,
                    source TEXT NOT NULL DEFAULT '',
                    note TEXT NOT NULL DEFAULT ''
                );
                PRAGMA user_version = 1;
                """)
            fallthrough
        case 1:
            try connection.execute("""
                ALTER TABLE assets ADD COLUMN favorite INTEGER NOT NULL DEFAULT 0;
                PRAGMA user_version = 2;
                """)
            fallthrough
        case 2:
            try connection.execute("""
                ALTER TABLE assets ADD COLUMN title TEXT NOT NULL DEFAULT '';
                ALTER TABLE assets ADD COLUMN tags TEXT NOT NULL DEFAULT '';
                ALTER TABLE assets ADD COLUMN author TEXT NOT NULL DEFAULT '';
                ALTER TABLE assets ADD COLUMN acquired TEXT NOT NULL DEFAULT '';
                PRAGMA user_version = 3;
                """)
        case 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13: break
        default: throw CatalogError.unsupportedVersion
        }
        if version == 4 {
            // 旧台帳の音声の関連・解除をそのまま共通の付属テーブルへ移す。
            try connection.execute("ALTER TABLE audio_companions RENAME TO companions;")
        }
        if version == 6 {
            // 作品共通の字幕・関連原本は同じ役割で複数登録できる。
            try connection.execute("""
                DROP INDEX IF EXISTS trash_markers_path;
                DROP INDEX IF EXISTS trash_intents_path;
                ALTER TABLE trash_markers RENAME TO trash_markers_v6;
                ALTER TABLE trash_intents RENAME TO trash_intents_v6;
                """)
        }
        try connection.execute("""
            CREATE TABLE IF NOT EXISTS inbox_roots (
                id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, latest TEXT NOT NULL DEFAULT '',
                notify INTEGER NOT NULL DEFAULT 0
            );
            CREATE TABLE IF NOT EXISTS inbox (
                folder INTEGER NOT NULL REFERENCES inbox_roots(id), asset INTEGER NOT NULL REFERENCES assets(id),
                batch TEXT NOT NULL, pending INTEGER NOT NULL, PRIMARY KEY(folder,asset)
            );
            CREATE TABLE IF NOT EXISTS source_history (asset INTEGER NOT NULL UNIQUE REFERENCES assets(id));
            CREATE TABLE IF NOT EXISTS tag_history (kind TEXT NOT NULL, tag TEXT NOT NULL, UNIQUE(kind, tag));
            CREATE TABLE IF NOT EXISTS takes (
                id INTEGER PRIMARY KEY REFERENCES assets(id), metadata TEXT NOT NULL,
                label TEXT NOT NULL DEFAULT '{"name":"","note":""}'
            );
            CREATE TABLE IF NOT EXISTS take_marks (
                id INTEGER PRIMARY KEY REFERENCES takes(id), rejected INTEGER NOT NULL
            );
            CREATE TABLE IF NOT EXISTS works (
                id INTEGER PRIMARY KEY REFERENCES assets(id), info TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS versions (
                id INTEGER PRIMARY KEY REFERENCES assets(id), work INTEGER NOT NULL REFERENCES works(id),
                name TEXT NOT NULL DEFAULT '完成版', drt TEXT NOT NULL DEFAULT ''
            );
            CREATE TABLE IF NOT EXISTS posts (
                id INTEGER PRIMARY KEY, version INTEGER NOT NULL REFERENCES versions(id),
                platform TEXT NOT NULL, info TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS credit_drafts (
                version INTEGER NOT NULL REFERENCES versions(id), platform TEXT NOT NULL,
                info TEXT NOT NULL, PRIMARY KEY(version,platform)
            );
            CREATE TABLE IF NOT EXISTS review_marks (
                version INTEGER NOT NULL REFERENCES versions(id), platform TEXT NOT NULL,
                source TEXT NOT NULL, info TEXT NOT NULL, PRIMARY KEY(version,platform,source)
            );
            CREATE TABLE IF NOT EXISTS licenses (key TEXT PRIMARY KEY, info TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS license_sets (id INTEGER PRIMARY KEY REFERENCES assets(id), name TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS usage_edits (
                version INTEGER PRIMARY KEY REFERENCES versions(id), edits TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS usage_reports (
                version INTEGER PRIMARY KEY REFERENCES versions(id), report TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS exports (
                version INTEGER PRIMARY KEY REFERENCES versions(id), pair TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS companions (
                asset INTEGER PRIMARY KEY REFERENCES assets(id), relations TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS trash_markers (
                asset INTEGER NOT NULL REFERENCES assets(id), role TEXT NOT NULL,
                path TEXT NOT NULL, receipt TEXT NOT NULL, PRIMARY KEY(asset,role,path)
            );
            CREATE INDEX IF NOT EXISTS trash_markers_path ON trash_markers(path);
            CREATE TABLE IF NOT EXISTS trash_intents (
                asset INTEGER NOT NULL REFERENCES assets(id), role TEXT NOT NULL,
                path TEXT NOT NULL, original TEXT NOT NULL, operation TEXT NOT NULL, PRIMARY KEY(asset,role,path)
            );
            CREATE INDEX IF NOT EXISTS trash_intents_path ON trash_intents(path);
            CREATE TABLE IF NOT EXISTS trash_last_batch (
                singleton INTEGER PRIMARY KEY CHECK(singleton=1), operation TEXT NOT NULL, batch TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS trash_last_attempt (
                singleton INTEGER PRIMARY KEY CHECK(singleton=1), operation TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS posting_metadata (asset INTEGER PRIMARY KEY REFERENCES assets(id), info TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS material_groups (id TEXT PRIMARY KEY, name TEXT NOT NULL, representative INTEGER NOT NULL REFERENCES assets(id));
            CREATE TABLE IF NOT EXISTS material_group_members (asset INTEGER PRIMARY KEY REFERENCES assets(id), group_id TEXT NOT NULL REFERENCES material_groups(id), position INTEGER NOT NULL, UNIQUE(group_id,position));
            CREATE TABLE IF NOT EXISTS filename_tag_rules (singleton INTEGER PRIMARY KEY CHECK(singleton=1), info TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS project_productions (
                project INTEGER PRIMARY KEY REFERENCES assets(id), work INTEGER REFERENCES works(id),
                draft TEXT NOT NULL DEFAULT ''
            );
            CREATE TABLE IF NOT EXISTS audio_sources (
                audio INTEGER PRIMARY KEY REFERENCES assets(id), project INTEGER NOT NULL REFERENCES assets(id)
            );
            CREATE INDEX IF NOT EXISTS audio_sources_project ON audio_sources(project);
            CREATE TABLE IF NOT EXISTS unregistered_materials (asset INTEGER PRIMARY KEY REFERENCES assets(id));
            -- register は原本を確認してから既存パスの area を更新する。情報編集だけでは復帰させない。
            CREATE TRIGGER IF NOT EXISTS reregister_material AFTER UPDATE OF area ON assets
            BEGIN
                DELETE FROM unregistered_materials WHERE asset=NEW.id;
            END;
            PRAGMA user_version = 13;
            INSERT OR IGNORE INTO versions(id,work) SELECT id,id FROM works;
            """)
        if version == 6 {
            try connection.execute("""
                INSERT INTO trash_markers SELECT * FROM trash_markers_v6;
                INSERT INTO trash_intents SELECT * FROM trash_intents_v6;
                DROP TABLE trash_markers_v6;
                DROP TABLE trash_intents_v6;
                """)
        }
        try connection.execute("COMMIT")
        db = connection
    }

    private var settings: URL { locations.support.appending(path: "Folders.json") }

    public func folders() throws -> LibraryFolders {
        do {
            let result = try JSONDecoder().decode(LibraryFolders.self, from: Data(contentsOf: settings))
            try result.validate()
            return result
        } catch CocoaError.fileReadNoSuchFile {
            return LibraryFolders()
        }
    }

    public func save(_ folders: LibraryFolders) throws {
        try folders.validate()
        try JSONEncoder().encode(folders).write(to: settings, options: .atomic)
    }

    public func preparePreviews() throws -> URL {
        try FileManager.default.createDirectory(at: locations.previews, withIntermediateDirectories: true)
        return locations.previews
    }

    /// 既存の入力欄を保持したまま、原本の場所に対して一意の ID を返す。
    @discardableResult
    public func register(_ file: URL, in library: Library) throws -> Int64 {
        var tags = AutomaticTagOperation()
        return try register(file, in: library, tagOperation: &tags)
    }

    func register(_ file: URL, in library: Library, tagOperation: inout AutomaticTagOperation) throws -> Int64 {
        guard file.isFileURL, file.host == nil || file.host == "" || file.host == "localhost",
              !file.hasDirectoryPath, !file.path.contains("\0") else { throw CatalogError.invalidFile }
        // 大小文字の異なる名前が同一か別かは保存先のファイルシステムに従う。
        let normalized = file.standardizedFileURL
        let values = try normalized.resourceValues(forKeys: [.canonicalPathKey, .isRegularFileKey])
        guard values.isRegularFile == true else { throw CatalogError.invalidFile }
        let path = values.canonicalPath ?? normalized.path
        try reconcileRestoredPath(path)
        try alignStoredPath(path, operation: &tagOperation)
        var tags = ""
        // 新規IDのみ。既存原本の再走査・改名元・復元・使用履歴は手入力タグを保持する。
        if library != .works {
            let context = try tagOperation.context ?? automaticTagContext()
            tagOperation.context = context
            let original = URL(fileURLWithPath: path)
            if context.enabled, context.accepts(original, library: library),
               try recordedArea(original) == nil {
                tags = TagText.storage(try context.additions(original, budget: &tagOperation.budget))
            }
        }
        let ids = try db.query("""
            INSERT INTO assets(area, path, tags) VALUES(?, ?, ?)
            ON CONFLICT(path) DO UPDATE SET area=CASE
                WHEN assets.area='works' AND EXISTS(SELECT 1 FROM versions WHERE id=assets.id) THEN assets.area
                ELSE excluded.area END
            RETURNING id
            """, [library.rawValue, path, tags]) { sqlite3_column_int64($0, 0) }
        guard let id = ids.first else { throw CatalogError.invalidRow }
        return id
    }

    /// ファイル名の合成・分解だけが変わったときに別 ID を発行しない。
    /// 比較用の索引は走査内だけで共有し、既存の重複は上書き・統合しない。
    private func alignStoredPath(_ path: String, operation: inout AutomaticTagOperation) throws {
        guard !path.utf8.allSatisfy({ $0 < 128 }) else { return }
        if operation.storedPaths == nil {
            let known = try db.query("SELECT path FROM assets") { String(cString: sqlite3_column_text($0, 0)) }
            operation.storedPaths = Dictionary(grouping: known, by: { $0 })
        }
        guard let matches = operation.storedPaths?[path] else {
            operation.storedPaths?[path] = [path]
            return
        }
        if matches.contains(where: { $0.utf8.elementsEqual(path.utf8) }) { return }
        guard matches.count == 1, let old = matches.first else { throw CatalogError.invalidFile }
        var before = stat(), current = stat()
        guard lstat(path, &current) == 0, current.st_mode & S_IFMT == S_IFREG,
              lstat(old, &before) == 0, TrashObjectIdentity(before) == TrashObjectIdentity(current)
        else { throw CatalogError.invalidFile }
        _ = try db.query("UPDATE assets SET path=? WHERE path=?", [path, old]) { _ in () }
        operation.storedPaths?[path] = [path]
    }

    public func update(id: Int64, source: String, note: String) throws {
        try edit([id], changes: [.source: source, .note: note])
    }

    public func edit(_ ids: [Int64], changes: [AssetField: String]) throws {
        guard !ids.isEmpty, !changes.isEmpty else { return }
        // 列名は列挙型の定数だけを使用する。値はすべてバインドする。
        let keys = AssetField.allCases.filter { changes[$0] != nil }
        let columns = keys.map { $0.rawValue + "=?" }.joined(separator: ", ")
        let values = try keys.map { try $0.normalized(changes[$0] ?? "") }
        try db.execute("BEGIN IMMEDIATE")
        do {
            for id in ids {
                try Task.checkCancellation()
                let rows = try db.query("UPDATE assets SET \(columns) WHERE id=? RETURNING id",
                                        values + [String(id)]) { sqlite3_column_int64($0, 0) }
                guard rows.first == id else { throw CatalogError.unknownRecord }
            }
            if let tags = changes[.tags] {
                let names = TagText.stored(try AssetField.tags.normalized(tags))
                var kinds = Set<MediaType>()
                for id in ids {
                    let kind = try db.query("SELECT path FROM assets WHERE id=? AND area='materials'", [String(id)]) {
                        MediaType(URL(fileURLWithPath: String(cString: sqlite3_column_text($0, 0))))
                    }
                    kinds.formUnion(kind)
                }
                for kind in kinds { try rememberTags(names, kind: kind) }
            }
            try db.execute("COMMIT")
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }

    @discardableResult
    public func toggleFavorite(id: Int64) throws -> Bool {
        let result = try db.query("UPDATE assets SET favorite=NOT favorite WHERE id=? RETURNING favorite",
                                  [String(id)]) { sqlite3_column_int($0, 0) != 0 }
        guard let value = result.first else { throw CatalogError.unknownRecord }
        return value
    }

    public func assets(in library: Library) throws -> [Asset] {
        let items = try recordedAssets(in: library)
        guard library == .materials else { return items }
        let inactive = try unregisteredMaterialIDs()
        return inactive.isEmpty ? items : items.filter { !inactive.contains($0.id) }
    }

    /// 過去の投稿情報と編集元の参照、付属の共有検査には登録を解除した記録も使う。
    func recordedAssets(in library: Library) throws -> [Asset] {
        var items = try db.query("SELECT id, path, source, note, favorite, title, tags, author, acquired FROM assets WHERE area=? ORDER BY id",
                     [library.rawValue]) { row in
            func text(_ column: Int32) throws -> String {
                guard let bytes = sqlite3_column_text(row, column) else { throw CatalogError.invalidRow }
                let length = Int(sqlite3_column_bytes(row, column))
                return String(decoding: UnsafeBufferPointer(start: bytes, count: length), as: UTF8.self)
            }
            let file = URL(fileURLWithPath: try text(1), isDirectory: false)
            return try Asset(id: sqlite3_column_int64(row, 0), library: library,
                             file: file, filename: file.lastPathComponent, media: MediaType(file),
                             source: text(2), note: text(3), favorite: sqlite3_column_int(row, 4) != 0,
                             title: text(5), tags: text(6), author: text(7), acquired: text(8))
        }
        if library != .works {
            let book = try licenses(), overrides = try postingOverrides()
            for index in items.indices { items[index].posting = postingInfo(items[index].id, book: book, overrides: overrides) }
        }
        if library != .footage { try attachAudioProjects(to: &items) }
        guard let policy = CompanionPolicy(library: library) else { return items }
        let related = try withCompanions(items, policy: policy)
        if library == .materials { return try withIntake(related, folders: folders()) }
        return related
    }
}

extension Catalog {
    /// 1 画面の参照先だけを再確認する。途中で読めなくなっても以前の台帳を保持する。
    public func scan(_ library: Library, analyzeFootage: Bool = true) async throws -> ScanResult {
        let snapshot = try inventory(library)
        if library == .works { return try workList(snapshot) }
        let source = library == .footage && analyzeFootage ? try await prepareTakes(snapshot) : snapshot
        let result = try addingAppearances(source)
        return library == .materials ? try withMaterialGroups(result) : result
    }

    func inventory(_ library: Library, companionEdit: CompanionEdit? = nil) throws -> ScanResult {
        let scope = try folders()
        var tagOperation = AutomaticTagOperation()
        guard library == .footage else {
            return try inventoryRoot(FolderRoot(library: library), scope: scope, companionEdit: companionEdit, tagOperation: &tagOperation)
        }
        // 撮影は1画面・1回の登録処理。各物理フォルダの未接続は従来どおりキャッシュを返すが、
        // 評価量超過などの例外で一方だけ新規自動タグを確定しない。
        var result: ScanResult?
        try atomicEdit {
            let main = try inventoryRoot(.footage, scope: scope, companionEdit: companionEdit, nested: true, tagOperation: &tagOperation)
            let photos = try inventoryRoot(.photos, scope: scope, nested: true, tagOperation: &tagOperation)
            let states = [FolderRoot.footage: main.state, .photos: photos.state]
            let state: FolderState = states.values.contains(.ready) ? .ready :
                states.values.contains(.unreadable) ? .unreadable :
                states.values.contains(.unavailable) ? .unavailable : .unconfigured
            result = ScanResult(state: state, items: main.items + photos.items,
                                transferContext: main.transferContext, trashConflicts: main.trashConflicts + photos.trashConflicts,
                                rootStates: states)
        }
        guard let result else { throw CatalogError.invalidRow }
        return result
    }

    private func inventoryRoot(_ source: FolderRoot, scope: LibraryFolders, companionEdit: CompanionEdit? = nil,
                               nested: Bool = false, tagOperation: inout AutomaticTagOperation) throws -> ScanResult {
        let library = source.library
        let inventory = Inventory.readRoot(source, folders: scope, timelines: library == .works)
        // 正常な場所は一括登録し、未接続の場所だけを台帳から補う。
        let states = inventory.materialStates
        let policy = source == .photos ? nil : CompanionPolicy(library: library)
        func cached(_ state: FolderState, missingOnly: Bool = false) throws -> ScanResult {
            let marks = try trashMarkers()
            let moved = Set(marks.filter { $0.role == .body }.map(\.asset))
            let known = try assets(in: library).filter { item in
                guard let location = scope.location(of: item.file.path), location.root == source,
                      source.accepts(item.media), !moved.contains(item.id), scope.includes(item.file) else { return false }
                return !missingOnly || states[location.path] != .ready
            }.map { asset in
                var item = asset
                item.companions = asset.companions.map { relation in
                    guard let marker = marks.first(where: { $0.asset == asset.id && $0.companion == relation.role }) else { return relation }
                    return CompanionRelation(role: relation.role, choice: relation.choice, candidates: relation.candidates,
                                             file: nil, needsReview: true, awaitingRestore: marker.file)
                }
                return item
            }
            return ScanResult(state: state, items: try library == .materials ? addingSpeech(known, state: state) : known,
                              rootStates: [source: state], materialStates: missingOnly ? states :
                                states.mapValues { $0 == .ready ? state : $0 })
        }
        guard inventory.state == .ready else {
            if companionEdit != nil { throw CompanionError.unavailable }
            return try cached(inventory.state)
        }

        let completed = library == .materials ? Set(try rawVersions().compactMap { $0.drt?.path }) : []
        var current = Set<Int64>()
        var perFolder = [String: [Int64: URL]]()
        var bodies: [Int64: URL] = [:]
        var conflicts: [URL] = []
        var availableWorkFiles: [URL] = []
        try db.execute(nested ? "SAVEPOINT inventory_root" : "BEGIN IMMEDIATE")
        do {
            let filtered = try reconcileTrash(inventory, edit: companionEdit)
            conflicts = filtered.conflicts
            availableWorkFiles = library == .works ? filtered.files : []
            if library != .works, tagOperation.context == nil {
                tagOperation.context = try automaticTagContext(scope)
            }
            for file in filtered.files where !completed.contains(file.path) && (library != .works || MediaType(file) == .video) {
                try Task.checkCancellation()
                let id = try register(file, in: library, tagOperation: &tagOperation)
                current.insert(id)
                if library == .materials, let location = scope.location(of: file.path) {
                    perFolder[location.path, default: [:]][id] = file
                }
                if policy?.acceptsBody(file) == true { bodies[id] = file }
            }
            if let policy {
                try updateCompanions(policy: policy, bodies: bodies, files: filtered.companions, edit: companionEdit, waiting: filtered.waiting)
            }
            for (root, state) in states where state == .ready {
                let materials = perFolder[root] ?? [:]
                let arrivals = try trackIntake(root: root, ids: Set(materials.keys))
                try groupArrivals(arrivals, files: materials, root: root)
            }
            try finishTrashReconciliation(filtered.restored)
            try Task.checkCancellation()
            try db.execute(nested ? "RELEASE inventory_root" : "COMMIT")
        } catch {
            if nested {
                try db.execute("ROLLBACK TO inventory_root; RELEASE inventory_root")
            } else { try db.execute("ROLLBACK") }
            if error is CocoaError {
                if companionEdit != nil { throw CompanionError.unavailable }
                return try cached(.unreadable)
            }
            throw error
        }
        let known = try assets(in: library)
        let items = known.filter { current.contains($0.id) }.map { asset in
            var item = asset
            item.companionInventoryReady = true
            return item
        }
        var visible = try library == .materials ? addingSpeech(items, state: .ready) : items
        if states.values.contains(where: { $0 != .ready }) {
            visible += try cached(.unavailable, missingOnly: true).items
        }
        return ScanResult(state: .ready, items: visible,
                          transferContext: policy == nil ? nil : CompanionTransferContext(folders: scope, known: known, current: current),
                          workExportFiles: availableWorkFiles, trashConflicts: conflicts, rootStates: [source: .ready], materialStates: states)
    }
}

extension Catalog {
    @discardableResult
    public func toggleRejected(id: Int64) throws -> Bool {
        let files = try db.query("SELECT path FROM assets WHERE id=? AND area=?", [String(id), Library.footage.rawValue]) {
            URL(fileURLWithPath: String(cString: sqlite3_column_text($0, 0)))
        }
        guard let file = files.first, MediaType(file) == .video else { throw CatalogError.unknownRecord }
        let rows = try db.query("""
            INSERT INTO take_marks(id, rejected)
                SELECT id, 1 FROM takes INNER JOIN assets USING(id) WHERE id=? AND area=?
            ON CONFLICT(id) DO UPDATE SET rejected=NOT rejected RETURNING rejected
            """, [String(id), Library.footage.rawValue]) { sqlite3_column_int($0, 0) != 0 }
        guard let value = rows.first else { throw CatalogError.unknownRecord }
        return value
    }

    func takeRecords() throws -> [Int64: TakeInfo] {
        let rows = try db.query("""
            SELECT id, metadata, label, COALESCE(rejected,0)
            FROM takes LEFT JOIN take_marks USING(id)
            """) { row -> (Int64, TakeInfo) in
            guard let bytes = sqlite3_column_text(row, 1), let label = sqlite3_column_text(row, 2)
            else { throw CatalogError.invalidRow }
            let decoder = JSONDecoder()
            var record = try decoder.decode(TakeInfo.self, from: Data(String(cString: bytes).utf8))
            record.rejected = sqlite3_column_int(row, 3) != 0
            record.label = try decoder.decode(TakeLabel.self, from: Data(String(cString: label).utf8))
            return (sqlite3_column_int64(row, 0), record)
        }
        return Dictionary(uniqueKeysWithValues: rows)
    }

    // 撮影日時の再解析と手入力のメモは独立して更新する。
    func saveTakes(_ changes: [Int64: TakeInfo], metadataOnly: Bool) throws {
        let encoder = JSONEncoder()
        try db.execute("BEGIN IMMEDIATE")
        do {
            for (id, value) in changes {
                try Task.checkCancellation()
                let sql = metadataOnly
                    ? "INSERT INTO takes(metadata,id) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET metadata=excluded.metadata"
                    : "UPDATE takes SET label=? WHERE id=?"
                let data = metadataOnly ? try encoder.encode(value) : try encoder.encode(value.label)
                let result = try db.query(sql + " RETURNING id", [String(decoding: data, as: UTF8.self), String(id)]) {
                    sqlite3_column_int64($0, 0)
                }
                guard result.first == id else { throw CatalogError.unknownRecord }
            }
            try db.execute("COMMIT")
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }
}

extension URL {
    /// SQLite は濁点の合成・分解を区別する。登録時と同じディスク上の表記を照合に使う。
    /// Swift の文字列として等しい場合に限り、別名やリンク先への置換はしない。
    var catalogFilePath: String {
        let fresh = URL(fileURLWithPath: path, isDirectory: false)
        guard let actual = try? fresh.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath,
              actual == path else { return path }
        return actual
    }
}

extension Catalog {
    func recordedArea(_ file: URL) throws -> Library? {
        try db.query("SELECT area FROM assets WHERE path=?", [file.catalogFilePath]) { row in
            guard let text = sqlite3_column_text(row, 0), let area = Library(rawValue: String(cString: text))
            else { throw CatalogError.invalidRow }
            return area
        }.first
    }

    func works() throws -> [Int64: WorkInfo] {
        let result = try db.query("SELECT id,info FROM works") { row -> (Int64, WorkInfo) in
            guard let text = sqlite3_column_text(row, 1) else { throw CatalogError.invalidRow }
            let info = try JSONDecoder().decode(WorkInfo.self, from: Data(String(cString: text).utf8))
            return (sqlite3_column_int64(row, 0), info)
        }
        return Dictionary(uniqueKeysWithValues: result)
    }

    func registerWork(_ video: URL, detail: WorkInfo) throws -> Int64 {
        try db.execute("BEGIN IMMEDIATE")
        do {
            let id = try register(video, in: .works)
            try writeWork(detail, id: id, inserting: true)
            try insertVersion(id, work: id, name: "完成版", drt: nil)
            try db.execute("COMMIT")
            return id
        } catch {
            try db.execute("ROLLBACK")
            throw error
        }
    }

    func writeWork(_ detail: WorkInfo, id: Int64, inserting: Bool = false) throws {
        let json = String(decoding: try JSONEncoder().encode(detail), as: UTF8.self)
        let sql = inserting ? "INSERT INTO works(info,id) VALUES(?,?) ON CONFLICT(id) DO NOTHING"
                            : "UPDATE works SET info=? WHERE id=?"
        let ids = try db.query(sql + " RETURNING id", [json, String(id)]) { sqlite3_column_int64($0, 0) }
        guard ids.first == id else {
            if inserting { throw WorkError.duplicate }
            throw CatalogError.unknownRecord
        }
    }
}
