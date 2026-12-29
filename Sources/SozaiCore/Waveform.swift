import Accelerate
import AVFoundation

public struct Waveform: Sendable {
    public let peaks: [Float]
    public let duration: Double
}

/// ファイル全体をメモリに載せず、左右どちらかだけにある音も残す。
public actor WaveformReader {
    public static let shared = WaveformReader()
    private struct Entry {
        let date: Date?
        let size: Int?
        let value: Waveform
    }
    private var cache: [URL: Entry] = [:]
    public init() {}

    public func load(_ file: URL) throws -> Waveform {
        try Task.checkCancellation()
        guard file.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let info = try URL(fileURLWithPath: file.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        if let hit = cache[file], hit.date == info.contentModificationDate, hit.size == info.fileSize {
            return hit.value
        }
        let source = try AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: false)
        let total = Int(source.length)
        let format = source.processingFormat
        guard total > 0, format.sampleRate > 0, format.channelCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16384),
              let samples = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }

        let count = min(160, total)
        var peaks = [Float](repeating: 0, count: count)
        var position = 0
        while position < total {
            try Task.checkCancellation()
            try source.read(into: buffer)
            let end = min(total, position + Int(buffer.frameLength))
            guard end > position else { break }
            var cursor = position
            while cursor < end {
                let index = cursor * count / total
                let limit = min(end, ((index + 1) * total + count - 1) / count)
                for channel in 0..<Int(format.channelCount) {
                    var peak: Float = 0
                    vDSP_maxmgv(samples[channel] + (cursor - position), 1, &peak, vDSP_Length(limit - cursor))
                    if peak.isFinite { peaks[index] = max(peaks[index], peak) }
                }
                cursor = limit
            }
            position = end
        }
        guard position > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let result = Waveform(peaks: peaks, duration: Double(position) / format.sampleRate)
        if cache.count >= 512, let key = cache.keys.first { cache.removeValue(forKey: key) }
        cache[file] = Entry(date: info.contentModificationDate, size: info.fileSize, value: result)
        return result
    }
}
