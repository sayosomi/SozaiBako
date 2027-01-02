import SwiftUI

@MainActor
private final class DividerDrag: ObservableObject {
    @Published var hovered = false
    @Published var start: CGFloat?
}

struct PaneDivider: View {
    let label: String
    let width: CGFloat
    let range: ClosedRange<CGFloat>
    let direction: CGFloat
    let reset: Double
    @Binding var stored: Double
    let colors: Palette
    @StateObject private var drag = DividerDrag()

    var body: some View {
        let active = drag.hovered || drag.start != nil
        Rectangle()
            .fill(active ? colors.accent : colors.border)
            .frame(width: 1)
            .overlay {
                Capsule().fill(active ? colors.accent : colors.secondary.opacity(0.55))
                    .frame(width: 4, height: 36)
            }
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .zIndex(1)
            .onHover { inside in
                drag.hovered = inside
                if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if drag.hovered { NSCursor.pop(); drag.hovered = false }
            }
            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global)
                .onChanged { value in
                    if drag.start == nil { drag.start = width }
                    apply((drag.start ?? width) + direction * value.translation.width)
                }.onEnded { _ in drag.start = nil })
            .onTapGesture(count: 2) { stored = reset }
            .help("ドラッグで幅を変更、ダブルクリックで初期幅に戻す")
            .accessibilityLabel(label + "の幅")
            .accessibilityValue("\(Int(width)) ポイント")
            .accessibilityAdjustableAction { change in
                apply(width + (change == .increment ? 12 : -12))
            }
    }

    private func apply(_ value: CGFloat) {
        stored = min(range.upperBound, max(range.lowerBound, value.rounded()))
    }
}
