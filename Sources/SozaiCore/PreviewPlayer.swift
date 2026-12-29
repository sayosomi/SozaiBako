import AVFoundation
import Combine

/// すべての行で 1 台だけを共有する。停止時にはファイルへの参照も外す。
@MainActor
public final class PreviewPlayer: ObservableObject {
    public init() {}
    private var observers = Set<AnyCancellable>()
    public let player = AVPlayer()
    @Published public private(set) var file: URL?
    @Published public private(set) var playing = false
    @Published public private(set) var position: Double = 0
    @Published public private(set) var failed: URL?
    private var ticker: Task<Void, Never>?

    public func toggle(_ url: URL) {
        if url == file, playing {
            player.pause()
            playing = false
            ticker?.cancel()
            return
        }
        if url != file {
            stop()
            guard url.isFileURL else { failed = url; return }
            let item = AVPlayerItem(url: url)
            file = url
            for name in [AVPlayerItem.didPlayToEndTimeNotification, AVPlayerItem.failedToPlayToEndTimeNotification] {
                NotificationCenter.default.publisher(for: name, object: item)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self, weak item] notification in
                        guard let self, let item, self.player.currentItem === item else { return }
                        if notification.name == AVPlayerItem.didPlayToEndTimeNotification { self.stop() }
                        else { self.playbackFailed() }
                    }.store(in: &observers)
            }
            player.replaceCurrentItem(with: item)
        }
        player.play()
        playing = true
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if self.player.currentItem?.status == .failed || self.player.status == .failed {
                    self.playbackFailed()
                    return
                }
                let seconds = self.player.currentTime().seconds
                if seconds.isFinite { self.position = max(0, seconds) }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    public func keepOnly(_ selection: URL?) {
        if file != selection || (failed != nil && failed != selection) { stop() }
    }

    public func stop() {
        ticker?.cancel()
        ticker = nil
        observers.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if playing { playing = false }
        if position != 0 { position = 0 }
        if file != nil { file = nil }
        if failed != nil { failed = nil }
    }

    private func playbackFailed() {
        let url = file
        stop()
        failed = url
    }
}
