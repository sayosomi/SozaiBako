import Foundation
import SQLite3
@testable import SozaiCore
import Testing

@Test("濁点の合成形と分解形を両方記録した旧台帳を開き、現在の原本だけを渡す")
func unicodeCatalogStartup() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let fm = FileManager.default
    let base = ProcessInfo.processInfo.environment["SOZAI_GROUP_TEST_ROOT"].map { URL(fileURLWithPath: $0) } ?? tmp.root
    let folder = base.appending(path: UUID().uuidString)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: folder) }
    for n in 1...6 {
        for ext in ["wav", "txt", "lab"] {
            try Data("sample".utf8).write(to: folder.appending(path: "がっき-\(n).\(ext)"))
        }
    }
    var scope = LibraryFolders()
    try scope.addMaterials([folder])
    let db = try Catalog(locations: tmp.locations)
    try await db.save(scope)
    let first = try await db.scan(.materials)
    try #require(first.items.count == 6)
    let control = try Database(file: tmp.locations.support.appending(path: "Library.sqlite"))
    var aliases = [Int64: Int64]()
    for item in first.items {
        let path = item.file.catalogFilePath
        let nfc = path.precomposedStringWithCanonicalMapping
        let other = path.utf8.elementsEqual(nfc.utf8) ? path.decomposedStringWithCanonicalMapping : nfc
        let ids = try control.query("INSERT INTO assets(area,path) VALUES('materials',?) RETURNING id", [other]) {
            sqlite3_column_int64($0, 0)
        }
        let alias = try #require(ids.first)
        aliases[item.id] = alias
        _ = try control.query("INSERT INTO companions SELECT ?,relations FROM companions WHERE asset=?",
                              [String(alias), String(item.id)]) { _ in () }
    }
    let reopened = try Catalog(locations: tmp.locations)
    let scan = try await reopened.scan(.materials)
    #expect(scan.items.map(\.id) == first.items.map(\.id))
    #expect(try await reopened.recordedAssets(in: .materials).count == 12)
    let active = try #require(scan.items.first)
    let transfer = TransferPlan(targets: [active], original: \.file)
    #expect(transfer.verifiedFiles(targets: [active], context: scan.transferContext, folders: scope, original: \.file).count == 3)
    let request = [TrashTarget.asset(.materials, active.id)]
    let plan = try await reopened.prepareTrash(request)
    try #require(plan.canExecute && plan.fileCount == 3)
    let alias = try #require(aliases[active.id])
    #expect(try await !reopened.prepareTrash([.asset(.materials, alias)]).canExecute)
    try await reopened.edit([alias], changes: [.note: "別の記録"])
    #expect(try await !reopened.prepareTrash(request).canExecute)
    let result = try await reopened.executeTrash(plan, confirmed: true) { _ in
        Issue.record("別の所有者を検出したら移動しない")
        return TrashMoveOutcome(destination: nil, error: "unexpected")
    }
    #expect(result.outcome == .blocked)
    #expect(plan.files.allSatisfy { fm.fileExists(atPath: $0.path) })
    #expect(try await reopened.prepareTrash([.asset(.materials, scan.items[1].id)]).canExecute)
    #expect(try await reopened.scan(.materials).items.count == 6)
}

@Test("保存したパスの濁点表記だけが変わっても再走査で素材 ID とタグを保持する")
func unicodeCatalogRegistration() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let body = try tmp.file("materials/かばん.wav")
    _ = try tmp.file("materials/かばん.txt")
    let db = try Catalog(locations: tmp.locations)
    var scope = LibraryFolders()
    try scope.choose(body.deletingLastPathComponent(), for: .materials)
    try await db.save(scope)
    let asset = try #require(try await db.scan(.materials).items.first)
    let path = asset.file.catalogFilePath
    let nfc = path.precomposedStringWithCanonicalMapping
    let old = path.utf8.elementsEqual(nfc.utf8) ? path.decomposedStringWithCanonicalMapping : nfc
    let control = try Database(file: tmp.locations.support.appending(path: "Library.sqlite"))
    _ = try control.query("UPDATE assets SET path=?,tags='保存' WHERE id=?", [old, String(asset.id)]) { _ in () }
    let scan = try await db.scan(.materials)
    #expect(scan.items.map(\.id) == [asset.id])
    #expect(scan.items.first?.tagList == ["保存"])
    #expect(try await db.recordedAssets(in: .materials).count == 1)
    #expect(try await db.prepareTrash([.asset(.materials, asset.id)]).canExecute)
}
