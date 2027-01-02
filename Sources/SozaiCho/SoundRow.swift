import SozaiCore
import SwiftUI

@MainActor
private final class WaveState: ObservableObject {
    @Published var wave: Waveform?
    @Published var failed = false

    func load(_ file: URL) async {
        wave = nil
        failed = false
        do {
            let result = try await WaveformReader.shared.load(file)
            if !Task.isCancelled { wave = result }
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct SoundRow: View {
    let item: Asset
    let title: String
    let active: Bool
    let multiple: Bool
    let colors: Palette
    @ObservedObject var preview: PreviewPlayer
    let revision: Int
    let drag: DragSource
    let activate: () -> Void
    let select: () -> Void
    @StateObject private var state = WaveState()

    private var playing: Bool { preview.file == item.file && preview.playing }
    private var position: Double { preview.file == item.file ? preview.position : 0 }

    var body: some View {
        HStack(spacing: 12) {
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
                        .foregroundStyle(playing ? colors.surface : colors.blue)
                        .frame(width: 34, height: 34)
                        .background(playing ? colors.blue : colors.blue.opacity(0.13), in: Circle())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel((playing ? "一時停止 " : "試聴 ") + title)
            }
            Button(action: activate) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                        Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                            .frame(minWidth: 52, alignment: .leading).help(title)
                        // 狭い一覧でも名前を残し、付属ラベルと時間は収まる範囲で表示する。
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 6) {
                                ForEach(item.companions.filter { $0.file != nil }, id: \.role) { part in
                                    Text(part.role.label).font(.caption2.bold()).fixedSize()
                                        .padding(.horizontal, 4).padding(.vertical, 2)
                                        .background(colors.base, in: RoundedRectangle(cornerRadius: 3))
                                        .foregroundStyle(colors.secondary)
                                }
                                Spacer(minLength: 0)
                                durationLabel
                            }
                            HStack(spacing: 0) { Spacer(minLength: 0); durationLabel }
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(minHeight: 17)
                    if let excerpt = item.speech.excerpt {
                        Text(excerpt).font(.caption).foregroundStyle(colors.text)
                            .lineLimit(1).truncationMode(.tail)
                    }
                    if preview.failed == item.file {
                        Text("再生できません").foregroundStyle(colors.warning)
                    } else if let wave = state.wave {
                        graph(wave)
                    } else {
                        Text(state.failed ? "波形を読み込めません" : "波形を読み込み中…")
                            .font(.caption).foregroundStyle(colors.secondary)
                    }
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 45, alignment: .leading)
                .contentShape(Rectangle())
            }
            .accessibilityAddTraits(active ? .isSelected : [])
            .overlay { drag }
        }
        .task(id: revision) { await state.load(item.file) }
    }

    @ViewBuilder
    private var durationLabel: some View {
        if let wave = state.wave {
            let time = MediaTime.label(wave.duration)
            let current = MediaTime.label(position, precisionFor: wave.duration)
            Text(active ? current + " / " + time : time)
                .font(.caption).monospacedDigit().foregroundStyle(colors.secondary).fixedSize()
        }
    }

    private func graph(_ wave: Waveform) -> some View {
        let peak = max(0.00001, wave.peaks.max() ?? 0)
        let fraction = min(1, position / wave.duration)
        return Canvas { context, size in
            let n = min(wave.peaks.count, max(1, Int(size.width / 3)))
            let step = size.width / CGFloat(n)
            for i in 0..<n {
                let range = i * wave.peaks.count / n..<(i + 1) * wave.peaks.count / n
                let value = wave.peaks[range].max() ?? 0
                let height = max(1.5, CGFloat(value / peak) * size.height)
                let box = CGRect(x: CGFloat(i) * step, y: (size.height - height) / 2,
                                 width: max(1, step - 1), height: height)
                let ink = Double(i) / Double(n) < fraction ? colors.accent : colors.blue.opacity(0.65)
                context.fill(Path(roundedRect: box, cornerRadius: 1), with: .color(ink))
            }
        }.frame(height: 24)
    }
}

struct PlaybackControls: View {
    @ObservedObject var preview: PreviewPlayer
    let isVideo: Bool
    let hint: String
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            Label(preview.playing ? "一時停止" : (isVideo ? "再生" : "試聴"), systemImage: preview.playing ? "pause.fill" : "play.fill")
        }
        .help(hint)
        if preview.file != nil {
            Button { preview.stop() } label: { Image(systemName: "stop.fill") }
                .accessibilityLabel("停止").help("停止")
        }
    }
}
