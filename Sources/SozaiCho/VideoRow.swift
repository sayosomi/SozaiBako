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
                        .accessibilityLabel(item.rowTitle + " を再生・一時停止")
                        .overlay { drag }
                } else { playbackSurface }
            }
            HStack(spacing: 10) {
                Button(action: activate) {
                    HStack(spacing: 12) {
                        if !showing {
                            colors.raised.frame(width: 94, height: 56)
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
                                Text(item.rowTitle).fontWeight(.medium)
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
                        }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }
                .accessibilityAddTraits(active ? .isSelected : [])
                .overlay { drag }
                if multiple {
                    Button(action: activate) {
                        SelectionCheck(active: active, colors: colors).frame(width: 34, height: 34)
                    }.accessibilityLabel((active ? "選択を外す " : "選択する ") + item.rowTitle)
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
                    .accessibilityLabel((playing ? "一時停止 " : "再生 ") + item.file.lastPathComponent)
                }
            }
        }
        .padding(10).background(colors.surface, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? colors.accent : colors.border,
                                                                  lineWidth: active ? 2 : 1))
        .task(id: revision) { await state.load(item.file) }
    }
}
