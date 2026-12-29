import AVFoundation
import SozaiCore
import Testing

private func writeTestSound(_ file: URL, frames: AVAudioFrameCount) throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 2))
    let data = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
    data.frameLength = frames
    let samples = try #require(data.floatChannelData)
    for i in 0..<Int(frames) {
        samples[0][i] = i == 0 ? 0.25 : 0
        samples[1][i] = i == Int(frames) - 1 ? -0.75 : 0
    }
    let output = try AVAudioFile(forWriting: file, settings: format.settings)
    try output.write(from: data)
}

@Test("左右の単発音と無音を複数ブロックにまたがって集計し、同じパスの更新も反映する")
func stereoPeaks() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let file = try tmp.file("test.wav")
    let reader = WaveformReader()
    await #expect(throws: (any Error).self) { try await reader.load(file) }
    try writeTestSound(file, frames: 32001)
    let wave = try await reader.load(file)
    #expect(wave.duration == 32001.0 / 16000)
    #expect(wave.peaks.count == 160)
    #expect(wave.peaks.first == 0.25)
    #expect(wave.peaks.last == 0.75)
    #expect(wave.peaks.dropFirst().dropLast().allSatisfy { $0 == 0 })
    try writeTestSound(file, frames: 80)
    let short = try await reader.load(file)
    #expect(short.peaks.count == 80)
    #expect(short.duration == 0.005)
}

@Test("一時停止は位置を保持し、切り替えと選択解除では前の項目を解放する")
@MainActor
func onePlayer() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let a = try tmp.file("a.wav"), b = try tmp.file("b.wav")
    try writeTestSound(a, frames: 48000)
    try writeTestSound(b, frames: 4000)
    let session = PreviewPlayer()
    session.player.isMuted = true
    session.toggle(a)
    for _ in 0..<80 where session.position == 0 { try await Task.sleep(for: .milliseconds(50)) }
    let first = try #require(session.player.currentItem)
    #expect(session.position > 0)
    session.toggle(a)
    #expect(!session.playing && session.position > 0)
    session.toggle(a)
    #expect(session.playing && session.player.currentItem === first)
    session.toggle(b)
    session.keepOnly(b)
    #expect(session.file == b && session.player.currentItem !== first)
    session.keepOnly(nil)
    #expect(session.player.currentItem == nil && session.position == 0)
    session.toggle(b)
    for _ in 0..<80 where session.file != nil { try await Task.sleep(for: .milliseconds(50)) }
    #expect(session.player.currentItem == nil && session.failed == nil && !session.playing)
}

@Test("1秒未満のSEは長さと位置をミリ秒で区別する")
func shortSoundLabels() {
    #expect(MediaTime.label(0.005) == "5 ms")
    #expect(MediaTime.label(0.25) == "250 ms")
    #expect(MediaTime.label(0.08, precisionFor: 0.25) == "80 ms")
    #expect(MediaTime.label(0, precisionFor: 0.25) == "0 ms")
    #expect(MediaTime.label(0.25, precisionFor: 2) == "0:00")
    #expect(MediaTime.label(61) == "1:01")
}
