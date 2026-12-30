import Foundation
import SozaiCore
import Testing

@Test("押しただけではクリックせず、閾値を超えたドラッグの成功・失敗・キャンセルは再クリックにならない")
func rowPointerGesture() {
    var gesture = RowPointerGesture()
    let start = CGPoint(x: 10, y: 10)
    gesture.press(at: start)
    let result1 = gesture.drag(to: CGPoint(x: 12, y: 10))
    #expect(!result1)
    let result2 = gesture.release(at: CGPoint(x: 12, y: 10), inside: true)
    #expect(result2)
    let result3 = gesture.release(at: start, inside: true)
    #expect(!result3)
    gesture.press(at: start)
    let result4 = gesture.drag(to: CGPoint(x: 13, y: 10))
    #expect(result4)
    let result5 = gesture.drag(to: CGPoint(x: 20, y: 20))
    #expect(!result5)
    gesture.cancel()
    let result6 = gesture.release(at: start, inside: true)
    #expect(!result6)
    gesture.press(at: start)
    let result7 = gesture.release(at: CGPoint(x: 18, y: 10), inside: true)
    #expect(!result7)
    gesture.press(at: start)
    let result8 = gesture.release(at: start, inside: false)
    #expect(!result8)
    gesture.press(at: start, primary: false)
    let result9 = gesture.drag(to: CGPoint(x: 20, y: 20))
    #expect(!result9)
    let result10 = gesture.release(at: start, inside: true)
    #expect(!result10)
    gesture.press(at: start)
    let result11 = gesture.release(at: start, inside: true, primary: false)
    #expect(!result11)
}

@Test("コンパクト音声の確定クリックだけが再生・一時停止・再開し、選択やドラッグを分離する")
@MainActor
func compactRowPlayback() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let a = try tmp.file("first.wav"), b = try tmp.file("second.wav"), picture = try tmp.file("photo.png")
    try writeTestSound(a, frames: 80000)
    try writeTestSound(b, frames: 80000)
    let db = try Catalog(locations: tmp.locations)
    let first = try await db.register(a, in: .materials)
    let second = try await db.register(b, in: .materials)
    let image = try await db.register(picture, in: .materials)
    let rows = try await db.assets(in: .materials)
    let firstRow = try #require(rows.first { $0.id == first })
    let secondRow = try #require(rows.first { $0.id == second })
    var selection = AssetSelection(), gesture = RowPointerGesture()
    let player = PreviewPlayer()
    player.player.isMuted = true
    defer { player.stop() }
    let point = CGPoint(x: 5, y: 5)
    func click(_ id: Int64, compact: Bool = true, extend: Bool = false, toggle: Bool = false) {
        gesture.press(at: point)
        if gesture.release(at: point, inside: true) {
            player.activateRow(id, in: rows, selection: &selection, compact: compact,
                               extend: extend, toggle: toggle, original: { $0.file })
        }
    }
    // 通常クリックでは選択だけ。
    click(first, compact: false)
    #expect(player.file == nil && selection.items(in: rows).map(\.id) == [first])
    // マウス押下は選択も再生も変えない。
    gesture.press(at: point)
    #expect(player.file == nil && selection.items(in: rows).map(\.id) == [first])
    if gesture.release(at: point, inside: true) {
        player.activateRow(second, in: rows, selection: &selection, compact: true, original: { $0.file })
    }
    #expect(player.file == secondRow.file && player.playing)
    #expect(selection.items(in: rows).map(\.id) == [second])
    let pausedItem = try #require(player.player.currentItem)
    click(second)
    #expect(!player.playing && player.player.currentItem === pausedItem)
    click(second)
    #expect(player.playing && player.player.currentItem === pausedItem)
    // 別行からのドラッグではその行だけを渡し、キャンセル後も選択・再生を維持。
    gesture.press(at: point)
    let result12 = gesture.drag(to: CGPoint(x: 10, y: 5))
    #expect(result12)
    #expect(selection.files(from: firstRow, in: rows) == [firstRow.file])
    gesture.cancel()
    let result13 = gesture.release(at: point, inside: true)
    #expect(!result13)
    #expect(selection.items(in: rows).map(\.id) == [second] && player.file == secondRow.file)
    // 別行の普通のクリックなら前の再生を外す。
    click(first)
    #expect(player.file == firstRow.file && player.player.currentItem !== pausedItem)
    click(second, extend: true)
    #expect(Set(selection.items(in: rows).map(\.id)) == [first, second])
    #expect(player.file == nil)
    click(first, toggle: true)
    #expect(selection.items(in: rows).map(\.id) == [second] && player.file == nil)
    click(second)
    #expect(player.file == secondRow.file)
    click(image)
    #expect(player.file == nil && selection.primary(in: selection.items(in: rows))?.id == image)
    // 非表示になった原本を要求しても以前の選択・再生対象を復活させない。
    player.activateRow(first, in: [secondRow], selection: &selection, compact: true, original: { $0.file })
    #expect(player.file == nil)
}

@Test("撮影テイクと作品の選択中の版を実原本で再生し、版切替と非表示で停止する")
@MainActor
func compactVideoPlayback() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let root = tmp.root.appending(path: "videos")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let a = root.appending(path: "take.mp4"), b = root.appending(path: "wide.mov"), c = root.appending(path: "short.mov")
    try await makeMovie(a, vertical: false)
    try await makeMovie(b, vertical: false)
    try await makeMovie(c, vertical: true)
    let db = try Catalog(locations: tmp.locations)
    let take = try await db.register(a, in: .footage)
    let work = try await db.saveWork(video: b, info: WorkInfo(video: b))
    let alternate = try await db.saveVersion(work: work, video: c, name: "short", drt: nil)
    let footage = try await db.assets(in: .footage)
    let works = try await db.scan(.works).items
    let row = try #require(works.first { $0.id == work })
    let version = try #require(row.versions.first { $0.id == alternate })
    let player = PreviewPlayer()
    player.player.isMuted = true
    defer { player.stop() }
    var selection = AssetSelection()
    player.activateRow(take, in: footage, selection: &selection, compact: true, original: { $0.file })
    #expect(player.file == footage.first?.file && player.playing)
    selection = AssetSelection()
    player.activateRow(work, in: [row], selection: &selection, compact: true, original: { _ in version.video })
    #expect(player.file == version.video && player.playing)
    #expect(selection.targets(from: row, in: [row]).map { _ in version.video } == [version.video])
    #expect(selection.targets(from: row, in: []).isEmpty)
    let previous = try #require(player.player.currentItem)
    player.activateRow(work, in: [row], selection: &selection, compact: true, original: { _ in version.video })
    #expect(player.file == version.video && !player.playing && player.player.currentItem === previous)
    // 版を選び直しただけでは再生せず、次の普通クリックで新しい版を再生する。
    let wide = try #require(row.versions.first { $0.id != alternate })
    player.keepOnly(wide.video)
    #expect(player.player.currentItem == nil)
    player.activateRow(work, in: [row], selection: &selection, compact: true, original: { _ in wide.video })
    #expect(player.file == wide.video && player.playing)
    player.keepOnly(nil)
    #expect(player.file == nil && player.player.currentItem == nil)
}
