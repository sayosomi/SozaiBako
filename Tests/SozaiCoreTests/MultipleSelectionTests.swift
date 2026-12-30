import Foundation
import SozaiCore
import Testing

private func multipleRows(_ tmp: TestStorage) async throws -> [Asset] {
    let db = try Catalog(locations: tmp.locations)
    for name in ["one.wav", "two.wav", "three.mov", "four.png"] {
        _ = try await db.register(tmp.file(name), in: .materials)
    }
    return try await db.assets(in: .materials)
}

@Test("初期選択と範囲を引き継いで複数モードに入り、最後まで追加解除し、終了時に通常選択に戻る")
func multipleModeLifecycle() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let rows = try await multipleRows(tmp)
    let a = rows[0], b = rows[1], c = rows[2], d = rows[3]
    var selection = AssetSelection()
    #expect(selection.items(in: rows).map(\.id) == [a.id])
    selection.setMultiple(true, in: rows)
    #expect(selection.multiple)
    #expect(selection.items(in: rows).map(\.id) == [a.id])
    let target = selection.activate(b.id, in: rows, compact: true, original: { $0.file })
    #expect(target == nil)
    #expect(selection.items(in: rows).map(\.id) == [a.id, b.id])
    let second = selection.activate(a.id, in: rows, compact: true, original: { $0.file })
    #expect(second == nil && selection.items(in: rows).map(\.id) == [b.id])
    selection.remove(b.id, in: rows)
    #expect(selection.items(in: rows).isEmpty)
    #expect(selection.targets(from: nil, in: rows).isEmpty)
    selection.remove(c.id, in: rows)
    #expect(selection.items(in: rows).isEmpty)
    _ = selection.activate(b.id, in: rows, compact: false, original: { $0.file })
    _ = selection.activate(d.id, in: rows, compact: true, extend: true, original: { $0.file })
    #expect(selection.items(in: rows).map(\.id) == [b.id, c.id, d.id])
    _ = selection.activate(a.id, in: rows, compact: false, toggle: true, original: { $0.file })
    #expect(selection.items(in: rows).map(\.id) == rows.map(\.id))
    selection.setMultiple(false, in: rows)
    #expect(!selection.multiple && selection.items(in: rows).map(\.id) == [a.id])
    selection.select(c.id, in: rows, extend: true)
    selection.setMultiple(true, in: rows)
    #expect(selection.items(in: rows).map(\.id) == [a.id, b.id, c.id])
    for item in rows { selection.remove(item.id, in: rows) }
    #expect(selection.items(in: rows).isEmpty)
    selection.setMultiple(false, in: rows)
    #expect(selection.items(in: rows).map(\.id) == [a.id])
    selection.select(a.id, in: rows, toggle: true)
    #expect(selection.items(in: rows).isEmpty)
    selection.setMultiple(true, in: rows)
    #expect(selection.multiple && selection.items(in: rows).isEmpty)
}

@Test("絞り込みで隠れた対象と選択なしは数えず、表示順・直接ドラッグ・範囲とグループを保つ")
func multipleVisibleTargets() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let rows = try await multipleRows(tmp)
    let a = rows[0], b = rows[1], c = rows[2], d = rows[3]
    var selection = AssetSelection()
    selection.selectGroup([d, a, c])
    selection.setMultiple(true, in: rows)
    #expect(selection.items(in: rows).map(\.id) == [a.id, c.id, d.id])
    #expect(selection.targets(from: a, in: rows).map(\.id) == [a.id, c.id, d.id])
    #expect(selection.targets(from: b, in: rows).map(\.id) == [b.id])
    let filtered = [b, c]
    #expect(selection.targets(from: nil, in: filtered).map(\.id) == [c.id])
    let pruned = selection.reconcile(in: filtered)
    #expect(pruned)
    #expect(selection.items(in: rows).map(\.id) == [c.id])
    #expect(selection.targets(from: a, in: filtered).isEmpty)
    // さらに絞って選択が0になっても、非選択行が暗黙の対象にならない。
    let prunedAgain = selection.reconcile(in: [b])
    #expect(prunedAgain)
    #expect(selection.multiple && selection.items(in: [b]).isEmpty)
    #expect(selection.targets(from: nil, in: rows).isEmpty)
    #expect(selection.targets(from: b, in: [b]).map(\.id) == [b.id])
    _ = selection.activate(b.id, in: rows, compact: true, original: { $0.file })
    _ = selection.activate(d.id, in: rows, compact: true, extend: true, original: { $0.file })
    #expect(selection.items(in: rows).map(\.id) == [b.id, c.id, d.id])
    selection.selectGroup([d, a])
    #expect(selection.multiple && selection.items(in: rows).map(\.id) == [a.id, d.id])
    selection.remove(d.id, in: rows)
    selection.remove(a.id, in: rows)
    #expect(selection.items(in: rows).isEmpty)
    let noChanges = selection.reconcile(in: rows)
    #expect(!noChanges)
    // 新しいライブラリの selection は明示選択とモードを持ち込まない。
    let reset = AssetSelection()
    #expect(!reset.multiple && reset.items(in: [d]).map(\.id) == [d.id])
}

@Test("複数選択中の音声・動画クリックは再生せず、ドラッグ取消と詳細解除でも選択だけを変える")
@MainActor
func multiplePlaybackAndDrag() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let wave = try tmp.file("voice.wav")
    try writeTestSound(wave, frames: 80000)
    let movie = tmp.root.appending(path: "clip.mp4")
    try await makeMovie(movie, vertical: false)
    let db = try Catalog(locations: tmp.locations)
    let a = try await db.register(wave, in: .materials)
    let b = try await db.register(movie, in: .materials)
    let rows = try await db.assets(in: .materials)
    let player = PreviewPlayer()
    player.player.isMuted = true
    defer { player.stop() }
    var selection = AssetSelection()
    player.activateRow(a, in: rows, selection: &selection, compact: true, original: { $0.file })
    #expect(player.playing)
    // モード開始のアプリと同じ手順。
    selection.setMultiple(true, in: rows)
    player.stop()
    #expect(selection.items(in: rows).map(\.id) == [a])
    player.activateRow(b, in: rows, selection: &selection, compact: true, original: { $0.file })
    #expect(player.file == nil && !player.playing)
    #expect(selection.items(in: rows).map(\.id) == [a, b])
    var gesture = RowPointerGesture()
    let point = CGPoint(x: 0, y: 0)
    gesture.press(at: point)
    let dragged = gesture.drag(to: CGPoint(x: 9, y: 0))
    #expect(dragged)
    #expect(selection.files(from: rows[0], in: rows) == rows.map(\.file))
    gesture.cancel()
    let click = gesture.release(at: point, inside: true)
    #expect(!click)
    #expect(player.file == nil && selection.items(in: rows).map(\.id) == [a, b])
    // 選択中の行の普通クリックは解除し、非選択行の普通クリックは追加する。
    player.activateRow(a, in: rows, selection: &selection, compact: true, original: { $0.file })
    #expect(player.file == nil && selection.items(in: rows).map(\.id) == [b])
    selection.remove(b, in: rows)
    #expect(selection.items(in: rows).isEmpty)
    player.activateRow(b, in: rows, selection: &selection, compact: true, original: { $0.file })
    #expect(player.file == nil && selection.items(in: rows).map(\.id) == [b])
    selection.setMultiple(false, in: rows)
    player.activateRow(b, in: rows, selection: &selection, compact: true, original: { $0.file })
    #expect(player.file == rows.first { $0.id == b }?.file && player.playing)
    // 選択の操作は音声本体・タグ・星・使用履歴の台帳を編集しない。
    #expect(try await db.assets(in: .materials) == rows)
}

@Test("作品の版と撮影グループにも共通選択を使い、対象外から始めたドラッグはその版1件だけ")
@MainActor
func multipleWorkVersionsAndTakes() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let first = try tmp.file("a.mov")
    let alternate = try tmp.file("a-short.mov")
    let second = try tmp.file("b.mov")
    let footage = try tmp.file("take.mp4")
    let db = try Catalog(locations: tmp.locations)
    let workA = try await db.saveWork(video: first, info: WorkInfo(video: first))
    let alt = try await db.saveVersion(work: workA, video: alternate, name: "short", drt: nil)
    let workB = try await db.saveWork(video: second, info: WorkInfo(video: second))
    let take = try await db.register(footage, in: .footage)
    let works = try await db.scan(.works).items
    let rowA = try #require(works.first { $0.id == workA })
    let rowB = try #require(works.first { $0.id == workB })
    let version = try #require(rowA.versions.first { $0.id == alt })
    func original(_ item: Asset) -> URL { item.id == workA ? version.video : item.file }
    var selection = AssetSelection()
    selection.select(workA, in: works)
    selection.setMultiple(true, in: works)
    #expect(selection.targets(from: rowB, in: works).map(original) == [rowB.file])
    let player = PreviewPlayer()
    player.player.isMuted = true
    defer { player.stop() }
    player.activateRow(workB, in: works, selection: &selection, compact: true, original: original)
    #expect(player.file == nil)
    #expect(Set(selection.targets(from: rowA, in: works).map(original)) == [version.video, rowB.file])
    #expect(selection.targets(from: nil, in: [rowA]).map(original) == [version.video])
    selection.remove(workA, in: works)
    #expect(selection.targets(from: nil, in: works).map(original) == [rowB.file])
    // 同じ選択実装で撮影グループをまとめて選択・解除できる。
    let takes = try await db.assets(in: .footage)
    selection = AssetSelection()
    selection.setMultiple(true, in: takes)
    selection.selectGroup(takes)
    #expect(selection.multiple && selection.targets(from: nil, in: takes).map(\.id) == [take])
    selection.remove(take, in: takes)
    #expect(selection.targets(from: nil, in: takes).isEmpty)
}

@Test("選択された2組の音声の本体と付属は6ファイル、検索で隠れると残った組だけになる")
func multipleCompanionInputs() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let one = try tmp.file("assets/one.wav")
    _ = try tmp.file("assets/one.txt")
    _ = try tmp.file("assets/one.lab")
    _ = try tmp.file("assets/two.wav")
    _ = try tmp.file("assets/two.txt")
    _ = try tmp.file("assets/two.lab")
    var folders = LibraryFolders()
    try folders.choose(one.deletingLastPathComponent(), for: .materials)
    let db = try Catalog(locations: tmp.locations)
    try await db.save(folders)
    let rows = try await db.scan(.materials).items
    let first = try #require(rows.first { $0.file.lastPathComponent == "one.wav" })
    let second = try #require(rows.first { $0.file.lastPathComponent == "two.wav" })
    var selection = AssetSelection()
    selection.select(first.id, in: rows)
    selection.setMultiple(true, in: rows)
    _ = selection.activate(second.id, in: rows, compact: true, original: { $0.file })
    let chosen = selection.targets(from: nil, in: rows)
    #expect(chosen.count == 2)
    #expect(chosen.reduce(0) { $0 + 1 + $1.companions.compactMap(\.file).count } == 6)
    var query = LibraryQuery()
    query.expression = "file:two.wav"
    let filtered = query.results(in: rows)
    selection.reconcile(in: filtered)
    let remaining = selection.targets(from: nil, in: filtered)
    #expect(remaining.map(\.id) == [second.id])
    #expect(remaining.reduce(0) { $0 + 1 + $1.companions.compactMap(\.file).count } == 3)
    #expect(selection.targets(from: nil, in: rows).map(\.id) == [second.id])
    try #require(try await db.scan(.materials).items == rows)
}
