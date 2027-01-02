import AVFoundation
import SozaiCore
import SwiftUI

struct PlaybackSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }

    static func dismantleNSView(_ view: NSView, coordinator: Void) {
        (view.layer as? AVPlayerLayer)?.player = nil
    }
}

@MainActor
final class PosterState: ObservableObject {
    @Published var poster: VideoPoster?
    @Published var failed = false
    @Published var narrow = false

    func load(_ file: URL, sample: Int? = nil) async {
        if sample == nil { poster = nil }
        failed = false
        do {
            let result = try await VideoReader.shared.load(file, sample: sample)
            if !Task.isCancelled { poster = result }
        } catch {
            if !Task.isCancelled { poster = nil; failed = true }
        }
    }
}

struct VideoRow: View {
    let item: Asset
    let title: String
    let active: Bool
    let multiple: Bool
    let colors: Palette
    @ObservedObject var preview: PreviewPlayer
    let revision: Int
    let drag: DragSource
    let compact: Bool
    let activate: () -> Void
    let select: () -> Void
    @StateObject private var state = PosterState()

    private var showing: Bool { preview.file == item.file }
    private var playing: Bool { showing && preview.playing }

    private var playbackSurface: some View {
        PlaybackSurface(player: preview.player)
            .frame(maxWidth: .infinity).frame(height: 188)
            .background(Color.black).clipShape(RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(false)
    }

    var body: some View {
        VStack(spacing: 8) {
            if showing {
                if compact {
                    Button(action: activate) { playbackSurface }
                        .accessibilityLabel(title + " を再生・一時停止")
                        .overlay { drag }
                } else { playbackSurface }
            }
            HStack(spacing: 10) {
                Button(action: activate) {
                    HStack(spacing: 12) {
                        if !showing && !state.narrow {
                            colors.raised.frame(minWidth: 28, idealWidth: 94, maxWidth: 94).frame(height: 56)
                                .overlay {
                                    if let poster = state.poster {
                                        Image(decorative: poster.image, scale: 1).resizable().scaledToFit()
                                    } else if state.failed {
                                        Image(systemName: "film").foregroundStyle(colors.secondary)
                                    } else {
                                        ProgressView().controlSize(.small)
                                    }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                                Text(title).fontWeight(.medium)
                                    .lineLimit(1).truncationMode(.middle)
                            }
                            if preview.failed == item.file {
                                Text("再生できません").foregroundStyle(colors.warning).font(.caption)
                            } else if let poster = state.poster {
                                let elapsed = MediaTime.label(preview.position, precisionFor: poster.duration)
                                Text((showing ? elapsed + " / " : "") + MediaTime.label(poster.duration))
                                    .monospacedDigit().font(.caption).foregroundStyle(colors.secondary)
                            } else if state.failed {
                                Text("画像を取得できません").foregroundStyle(colors.secondary).font(.caption)
                            }
                        }.lineLimit(1)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .overlay { drag }
                if multiple {
                    Button(action: activate) {
                        SelectionCheck(active: active, colors: colors).frame(width: 34, height: 34)
                    }.accessibilityLabel((active ? "選択を外す " : "選択する ") + title)
                } else {
                    Button {
                        select()
                        preview.toggle(item.file)
                    } label: {
                        Image(systemName: playing ? "pause.fill" : "play.fill")
                            .foregroundStyle(colors.purple).frame(width: 34, height: 34)
                            .background(colors.purple.opacity(0.15), in: Circle())
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel((playing ? "一時停止 " : "再生 ") + title)
                }
            }
            .frame(minHeight: showing ? nil : 56)
            .onGeometryChange(for: Bool.self) { $0.size.width < 185 } action: { state.narrow = $0 }
        }
        .task(id: revision) { await state.load(item.file) }
    }
}
