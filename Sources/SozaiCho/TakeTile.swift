import SozaiCore
import SwiftUI

struct VisibleTakes: Identifiable {
    let group: TakeGroup
    let items: [Asset]
    var id: Int64 { group.id }
}

enum TakeLayout: String, CaseIterable {
    case grid = "グリッド", strip = "フィルムストリップ"
    var icon: String { self == .grid ? "square.grid.2x2" : "film" }
}

private struct SceneImage: View {
    let file: URL
    let sample: Int
    let colors: Palette
    @StateObject private var state = PosterState()

    var body: some View {
        colors.raised.overlay {
            if let poster = state.poster {
                Image(decorative: poster.image, scale: 1).resizable().scaledToFit()
            } else if state.failed {
                Image(systemName: "film").foregroundStyle(colors.secondary)
            } else {
                ProgressView().controlSize(.mini)
            }
        }
        .clipped()
        .task(id: sample) { await state.load(file, sample: sample) }
        .onDisappear { state.poster = nil }
    }
}

@MainActor
private final class Pointer: ObservableObject {
    @Published var scene: Int?
}

struct TakeTile: View {
    let item: Asset
    let style: TakeLayout
    let active: Bool
    let multiple: Bool
    var available = true
    let colors: Palette
    @ObservedObject var preview: PreviewPlayer
    let revision: Int
    let drag: DragSource
    let activate: () -> Void
    let select: () -> Void
    let togglePlayback: () -> Void
    @StateObject private var pointer = Pointer()
    private var playing: Bool { preview.file == item.file }

    private var trackingDrag: DragSource {
        var view = drag
        if !playing && available {
            view.scrub = { fraction in
                let next = fraction.map(FilmSample.index)
                if pointer.scene != next { pointer.scene = next }
            }
        }
        return view
    }

    var body: some View {
        VStack(spacing: 5) {
            Button(action: activate) {
                Color.clear.aspectRatio(style == .grid || playing ? 16/9 : 6, contentMode: .fit)
                    .frame(maxHeight: playing ? 200 : 150)
                    .overlay {
                        GeometryReader { geo in
                            scenes
                                .frame(width: geo.size.width, height: geo.size.height)
                                .contentShape(Rectangle())
                                .overlay { trackingDrag }
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .accessibilityLabel(item.rowTitle)
            .accessibilityAddTraits(active ? .isSelected : [])
            HStack(spacing: 5) {
                if item.take?.rejected == true { Text("NG").bold().foregroundStyle(colors.warning) }
                if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                Text(item.rowTitle).lineLimit(1).truncationMode(.middle).help(item.file.lastPathComponent)
                Spacer(minLength: 0)
                if preview.failed == item.file {
                    Text("再生不可").foregroundStyle(colors.warning)
                } else if let seconds = item.take?.duration {
                    Text(MediaTime.label(seconds)).monospacedDigit().foregroundStyle(colors.secondary)
                }
                if multiple {
                    Button(action: activate) {
                        SelectionCheck(active: active, colors: colors).frame(width: 22, height: 22)
                    }.accessibilityLabel((active ? "選択を外す " : "選択する ") + item.rowTitle)
                } else {
                    Button {
                        select()
                        pointer.scene = nil
                        togglePlayback()
                    } label: {
                        Image(systemName: playing && preview.playing ? "pause.fill" : "play.fill")
                            .frame(width: 22, height: 22).foregroundStyle(colors.purple).contentShape(Rectangle())
                    }
                    .accessibilityLabel((playing && preview.playing ? "一時停止 " : "再生 ") + item.rowTitle)
                    .disabled(!available)
                }
            }
            .font(.caption)
            let size = item.take?.resolution ?? .unknown
            HStack(spacing: 5) {
                Label(size.label, systemImage: size.portrait ? "rectangle.portrait" : "rectangle")
                    .font(.caption).monospacedDigit().foregroundStyle(colors.blue)
                Spacer(minLength: 0)
                if let xml = item.companions.first(where: { $0.role == .xml }) {
                    if xml.needsReview {
                        Label("XML 要確認", systemImage: "exclamationmark.triangle")
                            .font(.caption2).foregroundStyle(colors.warning)
                            .help(xml.candidates.map(\.lastPathComponent).joined(separator: "\n"))
                    } else if let file = xml.file {
                        Label(file.lastPathComponent, systemImage: "doc")
                            .font(.caption2).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(colors.secondary).help(file.lastPathComponent)
                    }
                }
            }
        }
        .padding(7)
        .background(colors.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(active ? colors.accent : colors.border, lineWidth: active ? 2 : 1)
            .allowsHitTesting(false))
        .onDisappear { pointer.scene = nil }
    }

    @ViewBuilder private var scenes: some View {
        if !available {
            colors.raised.overlay { Text("原本不在").foregroundStyle(colors.secondary) }
        } else if playing {
            PlaybackSurface(player: preview.player).background(.black).allowsHitTesting(false)
        } else if style == .grid {
            SceneImage(file: item.file, sample: pointer.scene ?? 7, colors: colors).id(revision)
                .overlay(alignment: .bottomLeading) {
                    if let scene = pointer.scene, let length = item.take?.duration {
                        Text(MediaTime.label(FilmSample.seconds(scene, duration: length), precisionFor: length))
                            .monospacedDigit().font(.caption).foregroundStyle(.white).padding(4)
                            .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 5)).padding(4)
                    }
                }
        } else {
            HStack(spacing: 2) {
                ForEach(FilmSample.strip, id: \.self) { moment in
                    let hovered = pointer.scene.map { abs($0 - moment) <= 1 } == true
                    SceneImage(file: item.file, sample: hovered ? pointer.scene ?? moment : moment, colors: colors)
                        .overlay(Rectangle().strokeBorder(hovered ? colors.accent : .clear, lineWidth: 2))
                }
            }.id(revision)
        }
    }
}
