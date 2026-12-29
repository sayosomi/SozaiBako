import Foundation
import SozaiCore
import Testing

@Test("グループと項目を別々に並べ替え、非表示を含めた順番を復元する")
func sideOrder() throws {
    let groups: [SideItem] = [.library, .kinds]
    let rows: [SideItem] = [.all, .favorites, .missing]
    var layout = SidebarLayout()
    let movedGroup = layout.move(.library, to: .kinds, among: groups)
    let movedChild = layout.move(.missing, to: .all, among: rows)
    let invalid = layout.move(.missing, to: .library, among: groups + rows)
    #expect(movedGroup && movedChild && !invalid)
    layout.hidden = [.library, .all]
    let restored = try JSONDecoder().decode(SidebarLayout.self, from: JSONEncoder().encode(layout))
    #expect(restored.arranged(groups) == [.kinds])
    #expect(restored.arranged(groups, visibleOnly: false) == [.kinds, .library])
    #expect(restored.arranged(rows) == [.missing, .favorites])
    #expect(restored.arranged(rows, visibleOnly: false) == [.missing, .all, .favorites])
}

@Test("すべて非表示でも設定用の項目を失わず、新項目の追加や初期化ができる")
func sideReset() {
    let rows: [SideItem] = [.kind(.image), .kind(.audio)]
    var layout = SidebarLayout()
    let moved = layout.move(.kind(.image), to: .kind(.audio), among: rows)
    #expect(moved)
    layout.hidden = Set(rows)
    #expect(layout.arranged(rows).isEmpty)
    #expect(layout.arranged(rows, visibleOnly: false) == Array(rows.reversed()))
    #expect(layout.arranged(rows + [.kind(.timeline)]) == [.kind(.timeline)])
    layout = SidebarLayout()
    #expect(layout.arranged(rows) == rows)
}
