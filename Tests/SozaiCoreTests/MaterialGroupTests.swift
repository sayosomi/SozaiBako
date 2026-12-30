import AppKit
import Foundation
import SQLite3
@testable import SozaiCore
import Testing

private func groupedFixture(_ tmp: TestStorage, names: [String]) async throws -> (Catalog, ScanResult, URL) {
    for name in names { _ = try tmp.file("materials/" + name) }
    let root = tmp.root.appending(path:"materials",directoryHint:.isDirectory)
    let trash = try tmp.file("substitute/seed").deletingLastPathComponent()
    let canonical = URL(fileURLWithPath:try #require(try trash.resourceValues(forKeys:[.canonicalPathKey]).canonicalPath),isDirectory:true)
    var folders = LibraryFolders()
    try folders.choose(root,for:.materials)
    let db = try Catalog(locations:tmp.locations)
    try await db.save(folders)
    return (db,try await db.scan(.materials),canonical)
}

private func fakeGroupTrash(_ file: URL, in folder: URL) -> TrashMoveOutcome {
    let destination = folder.appending(path:UUID().uuidString + "-" + file.lastPathComponent)
    do {
        try FileManager.default.moveItem(at:file,to:destination)
        return TrashMoveOutcome(destination:destination,error:nil)
    } catch { return TrashMoveOutcome(destination:nil,error:error.localizedDescription) }
}

@Test("画像・音声・動画の異形式同種だけを登録し、追加、代表・名前変更、個別解除、解除・Undoを永続化")
func materialGroupLifecycle() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db,first,_) = try await groupedFixture(tmp,names:["a.png","b.jpg","c.psd","d.webp","a.wav","b.mp3","c.flac","a.mov","b.mp4"])
    let names = Dictionary(uniqueKeysWithValues:first.items.map { ($0.file.lastPathComponent,$0) })
    let a = try #require(names["a.png"]), b = try #require(names["b.jpg"]), c = try #require(names["c.psd"]), d = try #require(names["d.webp"])
    let wave = try #require(names["a.wav"]), mp3 = try #require(names["b.mp3"]), flac = try #require(names["c.flac"])
    let mov = try #require(names["a.mov"]), mp4 = try #require(names["b.mp4"])
    #expect(try await db.materialGroups().isEmpty)
    try await db.edit([a.id],changes:[.title:"代表の表示名",.tags:"独自",.note:"個別情報"])
    let initial = try await db.assets(in:.materials)
    await #expect(throws:MaterialGroupError.mixedKinds) { _ = try await db.createMaterialGroup(members:[a.id,wave.id],representative:a.id) }
    await #expect(throws:MaterialGroupError.invalid) { _ = try await db.createMaterialGroup(members:[a.id,a.id],representative:a.id) }
    _ = try await db.createMaterialGroup(members:[a.id,b.id],representative:a.id)
    _ = try await db.createMaterialGroup(members:[wave.id,mp3.id],representative:mp3.id,name:"音声")
    _ = try await db.createMaterialGroup(members:[mov.id,mp4.id],representative:mov.id,name:"動画")
    await #expect(throws:MaterialGroupError.alreadyGrouped) { _ = try await db.createMaterialGroup(members:[a.id,c.id],representative:c.id) }
    let original = try #require(try await db.materialGroups().first { $0.members.contains(a.id) })
    await #expect(throws:MaterialGroupError.invalid) { _ = try await db.editMaterialGroup(original,adding:[a.id]) }
    await #expect(throws:MaterialGroupError.mixedKinds) { _ = try await db.editMaterialGroup(original,adding:[flac.id]) }
    let extra = try #require(try await db.editMaterialGroup(original,adding:[c.id,d.id],name:"表情差分",representative:d.id))
    let changed = try #require(try await db.materialGroups().first { $0.id == original.id })
    #expect(changed.members == [a.id,b.id,c.id,d.id] && changed.representative == d.id)
    await #expect(throws:MaterialGroupError.stale) { _ = try await db.editMaterialGroup(original,name:"古い画面") }
    let reopened = try Catalog(locations:tmp.locations)
    let scan = try await reopened.scan(.materials)
    let projection = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:LibraryQuery())
    #expect(projection.rows.map(\.id).contains(d.id) && !projection.rows.map(\.id).contains(a.id))
    #expect(projection.headers[d.id]?.title == "表情差分")
    var sortedQuery = LibraryQuery(); sortedQuery.sort = .shortest
    let durations = [a.id:8.0,b.id:3.0,c.id:2.0,d.id:7.0,wave.id:1.0,mp3.id:4.0,mov.id:9.0,mp4.id:10.0,flac.id:6.0]
    let sortedView = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:sortedQuery,durations:durations)
    #expect(sortedView.rows.map(\.id) == [mp3.id,flac.id,d.id,mov.id])
    #expect(sortedView.headers[d.id]?.record.representative == d.id)
    let expanded = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:LibraryQuery(),expanded:[changed.id])
    #expect(Set(expanded.rows.filter { expanded.memberships[$0.id]?.record.id == changed.id }.map(\.id)) == Set(changed.members))
    let removal = try #require(try await reopened.editMaterialGroup(changed,removing:[d.id],name:""))
    let next = try #require(try await reopened.materialGroups().first { $0.id == changed.id })
    #expect(next.representative == a.id && next.name.isEmpty)
    let nextScan = try await reopened.scan(.materials)
    #expect(nextScan.materialGroups.first { $0.record.id == next.id }?.title == "代表の表示名")
    _ = try await reopened.editMaterialGroup(next,removing:[b.id,c.id])
    #expect(try await reopened.materialGroups().allSatisfy { $0.id != next.id })
    await #expect(throws:MaterialGroupError.stale) { try await reopened.undoEdit(removal) }
    // 別グループに改めて所属した素材は以前のグループ取消で上書きしない。
    _ = try await reopened.createMaterialGroup(members:[a.id,b.id],representative:b.id)
    await #expect(throws:MaterialGroupError.stale) { try await reopened.undoEdit(extra) }
    let audio = try #require(try await reopened.materialGroups().first { $0.members.contains(wave.id) })
    let add = try #require(try await reopened.editMaterialGroup(audio,adding:[flac.id]))
    let audio3 = try #require(try await reopened.materialGroups().first { $0.id == audio.id })
    #expect(audio3.members.count == 3 && audio3.representative == mp3.id)
    try await reopened.undoEdit(add)
    #expect(try await reopened.materialGroups().contains(audio))
    let dissolve = try #require(try await reopened.editMaterialGroup(audio,dissolve:true))
    #expect(try await reopened.materialGroups().allSatisfy { $0.id != audio.id })
    try await reopened.undoEdit(dissolve)
    #expect(try await reopened.materialGroups().contains(audio))
    let lost = try #require(try await reopened.editMaterialGroup(audio,dissolve:true))
    _ = try await reopened.createMaterialGroup(members:[wave.id,flac.id],representative:flac.id)
    let regrouped = try #require(try await reopened.materialGroups().first { $0.members.contains(wave.id) })
    await #expect(throws:MaterialGroupError.alreadyGrouped) { try await reopened.undoEdit(lost) }
    #expect(try await reopened.materialGroups().contains(regrouped))
    #expect(try await reopened.assets(in:.materials) == initial)
    for item in initial { #expect(try Data(contentsOf:item.file) == Data("original".utf8)) }
}

@Test("10件中2件だけ一致。折りたたみのドラッグは固定代表、編集・タグ・Finder・ゴミ箱は一致した実IDだけ")
@MainActor
func materialGroupProjectedTargets() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db,first,folder) = try await groupedFixture(tmp,names:(0..<10).map { "image-\($0).png" } + ["other.png"])
    let members = first.items.filter { $0.file.lastPathComponent != "other.png" }
    let other = try #require(first.items.first { $0.file.lastPathComponent == "other.png" })
    let rep = members[0], hitA = members[2], hitB = members[7]
    try await db.edit([hitA.id,hitB.id],changes:[.tags:"found"])
    _ = try await db.createMaterialGroup(members:members.map(\.id),representative:rep.id)
    let group = try #require(try await db.materialGroups().first)
    let scan = try await db.scan(.materials)
    var q = LibraryQuery(); q.text = "found"
    let view = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:q)
    #expect(view.rows.map(\.id) == [rep.id] && view.matchedCount == 2)
    #expect(view.matchedMembers(try #require(view.headers[rep.id])) == 2)
    var selection = AssetSelection()
    #expect(selection.operationTargets(in:view.rows,projection:view).map(\.id) == [hitA.id,hitB.id])
    #expect(selection.operationTargets(in:view.rows,projection:view,dragging:true).map(\.id) == [rep.id])
    let drag = TransferPlan(targets:selection.operationTargets(in:view.rows,projection:view,dragging:true),original:{ $0.file })
    #expect(drag.bodies == [rep.file])
    #expect(OriginalFiles.writers(for:drag.bodies).first?.string(forType:.fileURL) == rep.file.absoluteString)
    let menu = try #require(BodyFileContext(library:.materials,row:rep.id,selection:selection,visible:view.rows,projection:view))
    #expect(menu.files == [hitA.file,hitB.file] && menu.actions.contains(.editInfo) && menu.actions.contains(.editTags))
    #expect(menu.actions.contains(.manageGroup) && !menu.actions.contains(.createGroup))
    let adopted = try #require(menu.adoptedSelection(for:.editInfo,selection:selection,visible:view.rows,activeVersions:[:],projection:view))
    #expect(adopted.items(in:view.rows).map(\.id) == [rep.id])
    let targets = try #require(menu.currentTargets(library:.materials,selection:adopted,visible:view.rows,activeVersions:[:],projection:view))
    var tag = TagEdit(); tag.addTags(try #require(TagText.input(#"new-tag 春 "two words""#)))
    let tagReceipt = try #require(try await db.applyTags(tag, to:targets, materialGroupClaims:menu.materialGroupClaims))
    let afterTag = try await db.assets(in:.materials)
    #expect(afterTag.filter { $0.tagList.contains("new-tag") }.map(\.id) == [hitA.id,hitB.id])
    #expect(afterTag.filter { $0.tagList.contains("two words") && $0.tagList.contains("春") }.map(\.id) == [hitA.id,hitB.id])
    var exact = LibraryQuery(); exact.expression = #"tag:="two words""#
    #expect(exact.results(in:afterTag).map(\.id) == [hitA.id,hitB.id])
    try await db.undoEdit(tagReceipt)
    #expect(try await db.assets(in:.materials).allSatisfy { !$0.tagList.contains("new-tag") })
    _ = try await db.applyTags(tag, to:targets, materialGroupClaims:menu.materialGroupClaims)
    let actual = afterTag.filter { [hitA.id,hitB.id].contains($0.id) }
    _ = try await db.applyInfo(InfoAssist.changes(actual,fields:[.note:"selected"],filling:false))
    #expect(try await db.assets(in:.materials).filter { $0.note == "selected" }.map(\.id) == [hitA.id,hitB.id])
    let normal = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:LibraryQuery())
    selection.setMultiple(true,in:normal.rows)
    selection.selectGroup(normal.rows)
    #expect(selection.operationTargets(in:normal.rows,projection:normal).count == 11)
    #expect(Set(selection.operationTargets(in:normal.rows,projection:normal,dragging:true).map(\.id)) == [rep.id,other.id])
    // 使用履歴から実原本を開くときは、既に折りたたみ代表が表示中でも個別行へ展開する。
    for id in [rep.id, hitA.id, members[1].id] {
        for source in [view, normal] {
            let expansion = try #require(source.expansionForIndividual(id))
            #expect(expansion == group.id)
            let destination = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,
                query: source.matching.count == 2 ? q : LibraryQuery(), expanded:[expansion])
            var followed = AssetSelection()
            followed.select(id,in:destination.rows)
            #expect(destination.expansionForIndividual(id) == nil)
            #expect(followed.items(in:destination.rows).map(\.id) == [id])
            #expect(followed.operationTargets(in:destination.rows,projection:destination).map(\.id) == [id])
        }
    }
    let expanded = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:q,expanded:[group.id])
    #expect(expanded.rows.count == 10 && expanded.matching == [hitA.id,hitB.id])
    selection.selectGroup([members[1],hitA])
    #expect(selection.operationTargets(in:expanded.rows,projection:expanded).map(\.id) == [members[1].id,hitA.id])
    #expect(selection.operationTargets(in:expanded.rows,projection:expanded,dragging:true).map(\.id) == [members[1].id,hitA.id])
    let individual = try #require(BodyFileContext(library:.materials,row:members[1].id,selection:selection,visible:expanded.rows,projection:expanded))
    #expect(individual.actions.contains(.removeFromGroup))
    let fresh = try await db.scan(.materials)
    let freshView = MaterialGroupProjection(items:fresh.items,groups:fresh.materialGroups,query:q)
    selection.selectGroup(freshView.rows)
    let trash = try #require(TrashSelection(library:.materials,selection:selection,visible:freshView.rows,projection:freshView))
    #expect(trash.targets == [.asset(.materials,hitA.id),.asset(.materials,hitB.id)])
    let plan = try await db.prepareTrash(trash.targets,materialGroupClaims:trash.materialGroupClaims)
    #expect(trash.matchesPlan(plan) && plan.canExecute && plan.files == [hitA.file,hitB.file])
    let second = try Catalog(locations:tmp.locations)
    _ = try await second.editMaterialGroup(group,name:"別接続から変更")
    await #expect(throws: MaterialGroupError.stale) {
        try await db.verifyMaterialGroupClaims(try #require(trash.materialGroupClaims))
    }
    await #expect(throws: MaterialGroupError.stale) {
        _ = try await db.applyInfo(InfoAssist.changes(actual,fields:[.note:"stale group"],filling:false),
                                   materialGroupClaims:trash.materialGroupClaims)
    }
    await #expect(throws: MaterialGroupError.stale) {
        var staleTag = TagEdit(); staleTag.toggle("stale group")
        _ = try await db.applyTags(staleTag,to:actual,materialGroupClaims:trash.materialGroupClaims)
    }
    let stale = try await db.executeTrash(plan,confirmed:true) { _ in
        Issue.record("stale group must not move"); return TrashMoveOutcome(destination:nil,error:"unexpected")
    }
    #expect(stale.outcome == .blocked)
    let renamed = try await db.scan(.materials)
    let current = MaterialGroupProjection(items:renamed.items,groups:renamed.materialGroups,query:q)
    let request = try #require(TrashSelection(library:.materials,selection:selection,visible:current.rows,projection:current))
    let validated = try await db.prepareTrash(request.targets,materialGroupClaims:request.materialGroupClaims)
    let moved = try await db.executeTrashAndScan(validated,in:.materials,confirmed:true) { fakeGroupTrash($0,in:folder) }
    #expect(moved.result.moved.map(\.original.file) == [hitA.file,hitB.file])
    #expect(moved.scan?.materialGroups.first?.active.count == 8)
    #expect(members.filter { $0.id != hitA.id && $0.id != hitB.id }.allSatisfy { FileManager.default.fileExists(atPath:$0.file.path) })
    let restore = try #require(try await db.prepareTrashRestore())
    let restored = try await db.restoreTrashAndScan(restore,confirmed:true)
    #expect(restored.result.restoredCount == 2)
    #expect(restored.scans[.materials]?.materialGroups.first?.active.count == 10)
}

@Test("不在と確認済み移動を分け、代表の一時除外と復元、途中の明示解除でグループ所属を誤って復活させない")
func materialGroupMissingTrashAndRestore() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db,first,folder) = try await groupedFixture(tmp,names:["a.png","b.jpg","c.psd"])
    let a = try #require(first.items.first { $0.file.lastPathComponent == "a.png" })
    let b = try #require(first.items.first { $0.file.lastPathComponent == "b.jpg" })
    let c = try #require(first.items.first { $0.file.lastPathComponent == "c.psd" })
    try await db.edit([a.id],changes:[.title:"個別A",.note:"保持"])
    try await db.saveLicense(documented(),for:.asset(a.id),confirming:true)
    let video = try tmp.file("work.mov")
    let work = try await db.saveWork(video:video,info:WorkInfo(video:video))
    try await db.editUsage(work,action:.use(a.id))
    _ = try await db.createMaterialGroup(members:[a.id,b.id],representative:a.id)
    let original = try #require(try await db.materialGroups().first)
    let held = tmp.root.appending(path:"missing.png")
    try FileManager.default.moveItem(at:a.file,to:held)
    let missing = try await db.scan(.materials)
    let group = try #require(missing.materialGroups.first)
    #expect(group.active.count == 2 && group.representative?.id == a.id && group.unavailable.contains(a.id))
    let missingView = MaterialGroupProjection(items:missing.items,groups:missing.materialGroups,query:LibraryQuery())
    let missingRepresentative = try #require(group.representative)
    #expect(missingView.rows.contains { $0.id == a.id } && missingView.isUnavailable(missingRepresentative))
    // 不在の個別行は通常の scan.items にはない。選んだ旧素材の星を保存し、組の表示を再走査で更新する。
    let expandedMissing = MaterialGroupProjection(items:missing.items,groups:missing.materialGroups,
                                                   query:LibraryQuery(),expanded:[original.id])
    var individual = AssetSelection(); individual.select(a.id,in:expandedMissing.rows)
    let individualTarget = individual.operationTargets(in:expandedMissing.rows,projection:expandedMissing)
    #expect(individualTarget.map(\.id) == [a.id] && !individualTarget[0].favorite)
    #expect(!missing.items.contains { $0.id == a.id })
    try await db.setMaterialFavorites(individualTarget,value:true,materialGroupClaims:expandedMissing.claims(for:individual.items(in:expandedMissing.rows)))
    let starred = try await db.scan(.materials)
    let displayed = MaterialGroupProjection(items:starred.items,groups:starred.materialGroups,
                                            query:LibraryQuery(),expanded:[original.id])
    #expect(displayed.rows.first { $0.id == a.id }?.favorite == true)
    #expect(displayed.rows.first { $0.id == b.id }?.favorite == false)
    var favorites = LibraryQuery(); favorites.favoritesOnly = true
    let filtered = MaterialGroupProjection(items:starred.items,groups:starred.materialGroups,query:favorites)
    #expect(filtered.matching == [a.id] && filtered.collapsed[a.id]?.map(\.id) == [a.id])
    let root = a.file.deletingLastPathComponent(), offline = tmp.root.appending(path:"offline")
    try FileManager.default.moveItem(at:root,to:offline)
    let disconnected = try await db.scan(.materials)
    #expect(disconnected.state == .unavailable && disconnected.materialGroups.first?.record == original)
    try FileManager.default.moveItem(at:offline,to:root)
    try FileManager.default.moveItem(at:held,to:a.file)
    let old = try await db.scan(.materials)
    let oldView = MaterialGroupProjection(items:old.items,groups:old.materialGroups,query:LibraryQuery(),expanded:[original.id])
    var selected = AssetSelection(); selected.selectGroup(oldView.rows.filter { $0.id == a.id })
    let request = try #require(TrashSelection(library:.materials,selection:selected,visible:oldView.rows,projection:oldView))
    let plan = try await db.prepareTrash(request.targets,materialGroupClaims:request.materialGroupClaims)
    #expect(plan.canExecute && plan.usage.first?.work == work)
    let moved = try await db.executeTrashAndScan(plan,in:.materials,confirmed:true) { fakeGroupTrash($0,in:folder) }
    let remaining = try #require(moved.scan)
    let singleton = MaterialGroupProjection(items:remaining.items,groups:remaining.materialGroups,query:LibraryQuery())
    #expect(singleton.rows.map(\.id).contains(b.id))
    #expect(singleton.collapsed[b.id] == nil && singleton.memberships[b.id]?.record == original)
    #expect(singleton.memberships[b.id]?.representative?.id == b.id)
    #expect(!singleton.canCreate(singleton.rows.filter { [b.id,c.id].contains($0.id) }))
    await #expect(throws:MaterialGroupError.alreadyGrouped) { _ = try await db.createMaterialGroup(members:[b.id,c.id],representative:b.id) }
    var singletonSelection = AssetSelection()
    singletonSelection.select(b.id,in:singleton.rows)
    let singletonRequest = try #require(TrashSelection(library:.materials,selection:singletonSelection,
                                                        visible:singleton.rows,projection:singleton))
    #expect(singletonRequest.targets == [.asset(.materials,b.id)])
    let singletonPlan = try await db.prepareTrash(singletonRequest.targets,materialGroupClaims:singletonRequest.materialGroupClaims)
    #expect(singletonPlan.canExecute)
    let reopened = try Catalog(locations:tmp.locations)
    #expect(try await reopened.materialGroups() == [original])
    let restore = try #require(try await reopened.prepareTrashRestore())
    let recovered = try await reopened.restoreTrashAndScan(restore,confirmed:true)
    let restored = try #require(recovered.scans[.materials])
    #expect(restored.materialGroups.first?.representative?.id == a.id)
    #expect(restored.items.first { $0.id == a.id }?.note == "保持")
    #expect(restored.items.first { $0.id == a.id }?.appearances.first?.work == work)
    #expect(restored.items.first { $0.id == a.id }?.reviewState == .checked)
    #expect(try Data(contentsOf:a.file) == Data("original".utf8))
    let staleSingleton = try await db.executeTrash(singletonPlan,confirmed:true) { _ in
        Issue.record("restored member changed group scope"); return TrashMoveOutcome(destination:nil,error:"unexpected")
    }
    #expect(staleSingleton.outcome == .blocked)
    // 復元前に代表を明示変更すれば、元代表の復元後も新しい代表を維持する。
    let changePlan = try await reopened.prepareTrash([.asset(.materials,a.id)])
    _ = try await reopened.executeTrashAndScan(changePlan,in:.materials,confirmed:true) { fakeGroupTrash($0,in:folder) }
    _ = try await reopened.editMaterialGroup(original,representative:b.id)
    let newRep = try #require(try await reopened.materialGroups().first)
    let recoverRep = try #require(try await reopened.prepareTrashRestore())
    let restoredRep = try await reopened.restoreTrashAndScan(recoverRep,confirmed:true)
    #expect(restoredRep.scans[.materials]?.materialGroups.first?.representative?.id == b.id)
    // もう一度Aを移動し、復元前に明示解除してB/Cを別組にする。
    let secondPlan = try await reopened.prepareTrash([.asset(.materials,a.id)])
    _ = try await reopened.executeTrashAndScan(secondPlan,in:.materials,confirmed:true) { fakeGroupTrash($0,in:folder) }
    _ = try await reopened.editMaterialGroup(newRep,removing:[a.id])
    #expect(try await reopened.materialGroups().isEmpty)
    _ = try await reopened.createMaterialGroup(members:[b.id,c.id],representative:c.id)
    let newGroup = try #require(try await reopened.materialGroups().first)
    let again = try #require(try await reopened.prepareTrashRestore())
    let secondRecovery = try await reopened.restoreTrashAndScan(again,confirmed:true)
    #expect(secondRecovery.result.restoredCount == 1)
    #expect(try await reopened.materialGroups() == [newGroup])
    let final = try #require(secondRecovery.scans[.materials])
    let finalView = MaterialGroupProjection(items:final.items,groups:final.materialGroups,query:LibraryQuery())
    #expect(finalView.memberships[a.id] == nil && finalView.rows.contains { $0.id == a.id })
    #expect(finalView.memberships[c.id]?.record.members == [b.id,c.id])
}

@Test("旧台帳v9は未所属で開始し、v10のバックアップ復元でも所属と代表を保持")
func materialGroupMigrationBackup() async throws {
    let tmp = TestStorage(), other = TestStorage()
    let domain = "test." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName:domain))
    defer { try? tmp.remove(); try? other.remove(); defaults.removePersistentDomain(forName:domain) }
    let (db,first,_) = try await groupedFixture(tmp,names:["a.png","b.psd"])
    let a = first.items[0], b = first.items[1]
    try await db.edit([a.id],changes:[.note:"個別"])
    let connection = try Database(file:tmp.locations.support.appending(path:"Library.sqlite"))
    try connection.execute("DROP TABLE material_group_members; DROP TABLE material_groups; PRAGMA user_version=9;")
    let migrated = try Catalog(locations:tmp.locations)
    #expect(try await migrated.materialGroups().isEmpty)
    #expect(try connection.query("PRAGMA user_version"){sqlite3_column_int($0,0)} == [10])
    _ = try await migrated.createMaterialGroup(members:[a.id,b.id],representative:b.id,name:"グループ")
    let before = try await migrated.materialGroups()
    let backup = tmp.root.appending(path:"backup",directoryHint:.isDirectory)
    try await migrated.backup(to:backup,preferences:PersonalSettings(defaults))
    let parent = other.locations.support.deletingLastPathComponent()
    try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true)
    try Catalog.restore(from:backup,into:parent)
    try Catalog.activateRestore(at:other.locations,defaults:defaults)
    let restored = try Catalog(locations:other.locations)
    #expect(try await restored.materialGroups() == before)
    #expect(try await restored.assets(in:.materials).first { $0.id == a.id }?.note == "個別")
    let scan = try await restored.scan(.materials)
    #expect(scan.materialGroups.first?.representative?.id == b.id)
}

@Test("解除メニューの確定操作は設定画面を介さず対象のみを変更し、Undoと古い対象拒否を共有する")
func materialGroupImmediateMenus() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let (db, first, _) = try await groupedFixture(tmp,names:["a.png","b.jpg","c.psd","d.webp","other.png"])
    let members = first.items.filter { $0.file.lastPathComponent != "other.png" }
    let ids = members.map(\.id)
    try await db.edit([ids[1]],changes:[.tags:"matched",.note:"個別メモ"])
    _ = try await db.createMaterialGroup(members:ids,representative:ids[0],name:"固定名")
    let original = try #require(try await db.materialGroups().first)
    let before = try await db.assets(in:.materials)
    let scan = try await db.scan(.materials)
    var q = LibraryQuery(); q.text = "matched"
    let folded = MaterialGroupProjection(items:scan.items,groups:scan.materialGroups,query:q)
    let selection = AssetSelection()
    let menu = try #require(BodyFileContext(library:.materials,selection:selection,visible:folded.rows,projection:folded))
    #expect(menu.entries.map(\.asset) == [ids[1]])
    if case .settings(let group) = menu.materialGroupIntent(for:.manageGroup,projection:folded) { #expect(group.record == original) }
    else { Issue.record("management should still open settings") }
    #expect(menu.materialGroupIntent(for:.removeFromGroup,projection:folded) == nil)
    guard case .immediate(let dissolve) = menu.materialGroupIntent(for:.dissolveGroup,projection:folded) else {
        Issue.record("dissolve routed to settings"); return
    }
    #expect(dissolve.dissolve && dissolve.removing.isEmpty && dissolve.expected == original)
    let receipt = try #require(try await db.applyMaterialGroupImmediateEdit(dissolve))
    #expect(try await db.materialGroups().isEmpty)
    #expect(try await db.assets(in:.materials) == before)
    try await db.undoEdit(receipt)
    #expect(try await db.materialGroups() == [original])
    let expandedScan = try await db.scan(.materials)
    let expanded = MaterialGroupProjection(items:expandedScan.items,groups:expandedScan.materialGroups,query:q,expanded:[original.id])
    var individual = AssetSelection(); individual.setMultiple(true,in:expanded.rows)
    individual.selectGroup(expanded.rows.filter { [ids[0],ids[2]].contains($0.id) })
    let explicit = try #require(BodyFileContext(library:.materials,selection:individual,visible:expanded.rows,projection:expanded))
    guard case .immediate(let removal) = explicit.materialGroupIntent(for:.removeFromGroup,projection:expanded) else {
        Issue.record("remove routed to settings"); return
    }
    #expect(!removal.dissolve && removal.removing == [ids[0],ids[2]])
    let removed = try #require(try await db.applyMaterialGroupImmediateEdit(removal))
    let retained = try #require(try await db.materialGroups().first)
    #expect(retained.members == [ids[1],ids[3]] && retained.representative == ids[1] && retained.name == original.name)
    await #expect(throws:MaterialGroupError.stale) { _ = try await db.applyMaterialGroupImmediateEdit(removal) }
    try await db.undoEdit(removed)
    #expect(try await db.materialGroups() == [original])
    let second = try Catalog(locations:tmp.locations)
    _ = try await second.editMaterialGroup(original,name:"別接続")
    await #expect(throws:MaterialGroupError.stale) { _ = try await db.applyMaterialGroupImmediateEdit(dissolve) }
    #expect(try await db.materialGroups().first?.name == "別接続")
    #expect(try await db.assets(in:.materials) == before)
    for asset in before { #expect(try Data(contentsOf:asset.file) == Data("original".utf8)) }
}
