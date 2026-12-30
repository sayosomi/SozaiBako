import SwiftUI

/// グリッド、音声・動画の行、作品で共通のチェック表現。
struct SelectionCheck: View {
    let active: Bool
    let colors: Palette

    var body: some View {
        Image(systemName: active ? "checkmark.square.fill" : "square")
            .font(.title3)
            .foregroundStyle(active ? colors.accent : colors.secondary)
            .padding(3)
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 5))
    }
}
