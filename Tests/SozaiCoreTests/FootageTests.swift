import Foundation
@testable import SozaiCore
import Testing

@Test("同じ日で30分以内のテイクを撮影順にまとめ、日付またぎと時刻不明を分離する")
func takeGroups() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let db = try Catalog(locations: tmp.locations)
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let midnight = try #require(cal.date(from: DateComponents(year: 2024, month: 5, day: 11)))
    let offsets: [Double?] = [-1, -60, 1, 1801, 3602, nil, nil]
    for n in offsets.indices {
        try await db.register(tmp.file("撮影/T0\(n).mov"), in: .footage)
    }
    var items = try await db.assets(in: .footage)
    for i in items.indices {
        items[i].take = TakeInfo(recorded: offsets[i].map { midnight.addingTimeInterval($0) },
                                 duration: 1, modified: nil, bytes: 0)
    }
    let groups = TakeGroup.organize(items, calendar: cal)
    #expect(groups.map { $0.items.map(\.file.lastPathComponent) } ==
        [["T04.mov"], ["T02.mov", "T03.mov"], ["T01.mov", "T00.mov"], ["T05.mov", "T06.mov"]])
    #expect(groups.last?.dateLabel == "撮影日時不明")
}

@Test("通常の走査は撮影映像を解析せず、共通メモと個別メモは再解析や再起動後も独立して残る")
func persistedTakeNotes() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let folder = try tmp.file("素材/撮影/01.mov").deletingLastPathComponent()
    _ = try tmp.file("素材/撮影/02.mov")
    var folders = LibraryFolders()
    try folders.choose(folder.deletingLastPathComponent(), for: .materials)
    try folders.choose(folder, for: .footage)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let ordinary = try await db.scan(.materials)
    #expect(ordinary.items.isEmpty)
    _ = try await db.scan(.footage, analyzeFootage: false)
    let notAnalyzed = try await db.takeRecords()
    #expect(notAnalyzed.isEmpty)
    let first = try await db.scan(.footage)
    let group = try #require(TakeGroup.organize(first.items).first)
    var label = TakeLabel()
    label.name = "公園"
    label.note = "散歩"
    try await db.updateGroup(group.items.map(\.id), label: label)
    try await db.edit([group.id], changes: [.note: "鳥の声"])
    let again = try Catalog(locations: tmp.locations)
    let updated = try await again.scan(.footage)
    #expect(updated.items.map(\.note) == ["鳥の声", ""])
    #expect(updated.items.allSatisfy { $0.take?.recorded == nil && $0.take?.label == label })
    var q = LibraryQuery()
    q.text = "公園 散歩"
    #expect(q.results(in: updated.items).count == 2)
    q.text += " 鳥"
    #expect(q.results(in: updated.items).map(\.id) == [group.id])
}

@Test("フォルダ登録後の初回解析前に切断しても共通メモを保存でき、復帰後に映像情報を補える")
func notesBeforeFirstAnalysis() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let movie = try tmp.file("撮影/仮").deletingLastPathComponent().appending(path: "映像.mov")
    try await makeMovie(movie, vertical: false)
    let folder = movie.deletingLastPathComponent()
    let away = tmp.root.appending(path: "不在")
    let db = try Catalog(locations: tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(folder, for: .footage)
    try await db.save(folders)
    _ = try await db.scan(.footage, analyzeFootage: false)
    try FileManager.default.moveItem(at: folder, to: away)
    let offline = try await db.scan(.footage)
    #expect(offline.state == .unavailable)
    let item = try #require(offline.items.first)
    #expect(item.take?.duration == nil)
    var label = TakeLabel()
    label.note = "帰宅後に確認する"
    try await db.updateGroup([item.id], label: label)
    try FileManager.default.moveItem(at: away, to: folder)
    let back = try await db.scan(.footage)
    let info = try #require(back.items.first?.take)
    #expect(info.label == label)
    #expect(info.duration == 0.25)
}

@Test("3列でも撮影グループの改行をまたいで隣の行に移動し、範囲選択でテイクを飛ばさない")
func takeNavigation() {
    let sizes = [1, 1, 4, 2]
    #expect(KeyAction.down.adjacentTake(from: 0, columns: 3, groupSizes: sizes) == 1)
    #expect(KeyAction.extendUp.adjacentTake(from: 1, columns: 3, groupSizes: sizes) == 0)
    #expect(KeyAction.extendDown.adjacentTake(from: 4, columns: 3, groupSizes: sizes) == 5)
    #expect(KeyAction.up.adjacentTake(from: 7, columns: 3, groupSizes: sizes) == 5)
    #expect(KeyAction.down.adjacentTake(from: 7, columns: 3, groupSizes: sizes) == 7)
    #expect(KeyAction.left.adjacentTake(from: 1, columns: 3, groupSizes: sizes) == nil)
}
