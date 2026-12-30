import SozaiCore
import SwiftUI

@MainActor
private final class PictureState: ObservableObject {
    @Published var image: CGImage?
    @Published var failed = false

    func load(_ file: URL, size: ImageReader.Size, requireCanonical: Bool) async {
        image = nil
        failed = false
        do {
            let picture = try await ImageReader.shared.load(file, size: size, requireCanonical: requireCanonical)
            if !Task.isCancelled { image = picture }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct Picture: View {
    let file: URL
    let colors: Palette
    var size: ImageReader.Size = .thumbnail
    var requireCanonical = false
    @StateObject private var state = PictureState()

    var body: some View {
        Canvas { context, box in
            let step: CGFloat = size == .thumbnail ? 9 : 16
            for y in 0..<Int(ceil(box.height / step)) {
                for x in stride(from: y % 2, to: Int(ceil(box.width / step)), by: 2) {
                    let tile = CGRect(x: CGFloat(x) * step, y: CGFloat(y) * step, width: step, height: step)
                    context.fill(Path(tile), with: .color(colors.secondary.opacity(0.13)))
                }
            }
        }
        .background(colors.raised)
        .overlay {
            if let image = state.image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else if state.failed {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(colors.warning)
                    .help("画像を読み込めません")
                    .accessibilityLabel("画像を読み込めません")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9))
        .task(id: file) { await state.load(file, size: size, requireCanonical: requireCanonical) }
    }
}

struct ImageOverlay: View {
    let item: Asset
    let colors: Palette
    let close: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(item.rowTitle).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("閉じる", action: close)
            }
            Picture(file: item.file, colors: colors, size: .expanded, requireCanonical: item.library == .footage)
        }
        .foregroundStyle(colors.text)
        .padding(18)
        .frame(width: 730, height: 520)
        .background(colors.surface)
    }
}
