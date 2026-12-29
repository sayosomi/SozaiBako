import AVFoundation

public enum LibrarySort: String, Codable, CaseIterable, Sendable {
    case shortest = "短い順"
    case longest = "長い順"

    case highest = "解像度が高い順"
    case lowest = "解像度が低い順"

    public var ascending: Bool { self == .shortest || self == .lowest }
    public var byLength: Bool { self == .shortest || self == .longest }
    public static func options(in library: Library) -> [Self] {
        library == .footage ? allCases : [.shortest, .longest]
    }
}

/// 長さの条件・並べ替えで必要になった時だけ使う。波形やポスターは作らない。
public actor DurationReader {
    private struct Entry {
        let date: Date
        let bytes: Int
        let seconds: Double
    }
    private var cache = [URL: Entry]()
    public init() {}

    public func read(_ files: [Int64: URL]) async throws -> [Int64: Double] {
        var lengths = [Int64: Double]()
        for (id, file) in files {
            try Task.checkCancellation()
            guard file.isFileURL, [.audio, .video].contains(MediaType(file)),
                  let info = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let date = info.contentModificationDate, let bytes = info.fileSize else { continue }
            if let entry = cache[file], entry.date == date, entry.bytes == bytes {
                lengths[id] = entry.seconds
                continue
            }
            let length: Double?
            if MediaType(file) == .audio, let audio = try? AVAudioFile(forReading: file) {
                length = Double(audio.length) / audio.processingFormat.sampleRate
            } else {
                length = try? await AVURLAsset(url: file).load(.duration).seconds
            }
            try Task.checkCancellation()
            guard let length, length.isFinite, length > 0 else { continue }
            cache[file] = Entry(date: date, bytes: bytes, seconds: length)
            lengths[id] = length
        }
        return lengths
    }
}

public extension MediaTime {
    /// 秒または分:秒。全角の数字・小数点・コロンも受け付ける。
    static func seconds(_ input: String) -> Double? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: .widthInsensitive, locale: nil)
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let last = parts.last,
              last.allSatisfy({ $0.isNumber || $0 == "." }),
              let seconds = Double(last), seconds.isFinite, seconds >= 0 else { return nil }
        if parts.count == 1 { return seconds }
        guard seconds < 60, parts[0].allSatisfy(\.isNumber), let minutes = Int(parts[0]) else { return nil }
        return Double(minutes) * 60 + seconds
    }

    static func input(_ seconds: Double?) -> String {
        guard let seconds else { return "" }
        return seconds.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...9)))
    }
}

public struct LengthRange: Equatable, Sendable {
    public var lower: Double?
    public var upper: Double?

    public init(lower: Double? = nil, upper: Double? = nil) {
        self.lower = lower
        self.upper = upper
    }

    public init?(_ low: String, _ high: String) {
        let lower = MediaTime.seconds(low)
        let upper = MediaTime.seconds(high)
        guard lower != nil || low.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              upper != nil || high.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              upper.map({ $0 > (lower ?? 0) }) ?? true else { return nil }
        self.init(lower: lower, upper: upper)
    }

    public var label: String {
        [lower.map { MediaTime.input($0) + "秒以上" }, upper.map { MediaTime.input($0) + "秒未満" }]
            .compactMap { $0 }.joined(separator: "・")
    }
}

public extension LibraryQuery {
    var lengthRange: LengthRange {
        get { LengthRange(lower: atLeast, upper: shorterThan) }
        set { atLeast = newValue.lower; shorterThan = newValue.upper }
    }
}
