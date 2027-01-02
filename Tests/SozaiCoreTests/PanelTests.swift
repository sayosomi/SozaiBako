import Foundation
import SozaiCore
import Testing

@Test("通常とコンパクトの保存位置・サイズ、外れた画面や小さい画面での復元")
func windowBounds() {
    let screen = CGRect(x: 800, y: 10, width: 1440, height: 860)
    let normal = CGRect(x: 860, y: 80, width: 950, height: 680)
    let compact = CGRect(x: 1720, y: 100, width: 390, height: 760)
    #expect(PanelGeometry.frame(saved: normal, compact: false, screen: screen) == normal)
    #expect(PanelGeometry.frame(saved: compact, compact: true, screen: screen) == compact)
    let initial = PanelGeometry.frame(saved: nil, compact: true, screen: screen)
    #expect(initial.width == 360 && initial.height > initial.width)
    let moved = PanelGeometry.frame(saved: CGRect(x: -300, y: -80, width: 4, height: 2),
                                    compact: true, screen: screen)
    #expect(moved.origin == screen.origin)
    #expect(moved.size == PanelGeometry.minimum(compact: true))
    let small = CGRect(x: 0, y: 0, width: 850, height: 580)
    #expect(PanelGeometry.frame(saved: normal, compact: false, screen: small) == small)
}

@Test("未確定入力と長押しでは呼び出さず、離してからの押下で再度切り替える")
func repeatGate() {
    var gate = CallKeyGate()
    let whileTyping = [gate.accepts(pressed: true, composing: true),
                       gate.accepts(pressed: true, composing: false),
                       gate.accepts(pressed: false, composing: false)]
    #expect(whileTyping == [false, false, false])
    for _ in 1...5 {
        let sequence = [gate.accepts(pressed: true, composing: false),
                        gate.accepts(pressed: true, composing: false),
                        gate.accepts(pressed: false, composing: true)]
        #expect(sequence == [true, false, false])
    }
}

@Test("ペイン調整は中央の一覧と検索欄を残し、幅を戻せば指定値を使う")
func paneWidths() {
    let small = PaneWidths(total: 780, left: 320, right: 430, rightVisible: true, searching: true)
    #expect(small.left + small.right <= 488)
    #expect(small.left >= 158 && small.right >= 284)
    let large = PaneWidths(total: 1280, left: 320, right: 430, rightVisible: true, searching: false)
    #expect(large.left == 320 && large.right == 430)
    #expect(large.leftRange.upperBound + large.right == 988)
    #expect(large.rightRange.upperBound + large.left == 988)
    let closed = PaneWidths(total: 780, left: 320, right: 430, rightVisible: false, searching: false)
    #expect(closed.left == 320 && closed.right == 0)
}
