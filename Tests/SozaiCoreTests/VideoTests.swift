import AVFoundation
import SozaiCore
import Testing

private func makeMovie(_ file: URL, vertical: Bool) async throws {
    let width = 320, height = 160
    let writer = try AVAssetWriter(url: file, fileType: .mov)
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
    try #require(adaptor.append(pixels, withPresentationTime: .zero))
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
