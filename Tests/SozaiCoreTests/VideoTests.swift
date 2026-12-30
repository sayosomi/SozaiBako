import AVFoundation
import SozaiCore
import Testing

func makeMovie(_ file: URL, vertical: Bool, frames: Int = 1) async throws {
    let width = 320, height = 160
    let writer = try AVAssetWriter(url: file, fileType: file.pathExtension.lowercased() == "mp4" ? .mp4 : .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height
    ])
    if vertical { input.transform = CGAffineTransform(rotationAngle: .pi / 2) }
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    var frame: CVPixelBuffer?
    let code = CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &frame)
    try #require(code == kCVReturnSuccess)
    let pixels = try #require(frame)
    CVPixelBufferLockBaseAddress(pixels, [])
    memset(CVPixelBufferGetBaseAddress(pixels), 0x55, CVPixelBufferGetDataSize(pixels))
    CVPixelBufferUnlockBaseAddress(pixels, [])
    let deadline = ContinuousClock.now + .seconds(8)
    for n in 0..<frames {
        while !input.isReadyForMoreMediaData && writer.status == .writing && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(input.isReadyForMoreMediaData)
        let time = CMTime(value: Int64(n), timescale: CMTimeScale(frames * 4))
        try #require(adaptor.append(pixels, withPresentationTime: time))
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: 1, timescale: 4))
    await writer.finishWriting()
    try #require(writer.status == .completed)
}

@Test("短尺動画の向きと長さを反映し、破損やキャンセル後も別の原本を参照できる")
func videoFrames() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let broken = try tmp.file("bad.mov")
    let horizontal = tmp.root.appending(path: "horizontal.mov")
    let vertical = tmp.root.appending(path: "vertical.mov")
    try await makeMovie(horizontal, vertical: false)
    try await makeMovie(vertical, vertical: true)
    let reader = VideoReader()
    let original = try Data(contentsOf: horizontal)
    await #expect(throws: (any Error).self) { try await reader.load(broken) }
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return try await reader.load(horizontal)
    }
    await #expect(throws: CancellationError.self) { try await cancelled.value }
    let frame = try await reader.load(horizontal)
    #expect(frame.image.width == 320 && frame.image.height == 160)
    #expect(abs(frame.duration - 0.25) < 0.01)
    let portrait = try await reader.load(vertical)
    #expect(portrait.image.width == 160 && portrait.image.height == 320)
    #expect(try Data(contentsOf: horizontal) == original)
    #expect(try FileManager.default.contentsOfDirectory(atPath: tmp.root.path).count == 3)
}

@Test("横方向の位置を短い動画の範囲内に収め、5場面から同じプレビューを再利用する")
func filmPositions() async throws {
    #expect(FilmSample.index(at: -1) == 0)
    #expect(FilmSample.index(at: 1) == 14)
    #expect(FilmSample.index(at: 0.5) == 7)
    #expect(FilmSample.index(at: .nan) == 7)
    let times = FilmSample.strip.map { FilmSample.seconds($0, duration: 0.25) }
    #expect(times.count == 5 && Set(times).count == 5)
    #expect(times == times.sorted())
    #expect(times.allSatisfy { $0 > 0 && $0 < 0.25 })
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    try FileManager.default.createDirectory(at: tmp.root, withIntermediateDirectories: true)
    let file = tmp.root.appending(path: "縦.mov")
    try await makeMovie(file, vertical: true)
    let reader = VideoReader()
    for sample in FilmSample.strip {
        let scene = try await reader.load(file, sample: sample)
        #expect(scene.image.height == 320 && scene.image.width == 160)
        let same = try await reader.load(file, sample: sample)
        #expect(scene === same)
    }
    let first = try await reader.load(file, sample: 0)
    let last = try await reader.load(file, sample: 14)
    #expect(first !== last)
    let pending = (0..<15).map { frame in Task { try await reader.load(file, sample: frame) } }
    for task in pending { task.cancel() }
    for task in pending { _ = try? await task.value }
    let again = try await reader.load(file, sample: 6)
    #expect(again.duration == 0.25)
}
