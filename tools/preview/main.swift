// 表示候補を先に絞り、表示範囲の変更時に未処理分を捨てる実験。
import AVFoundation
import ImageIO

enum Kind { case image, audio, footage }
struct Asset {
    let id: Int
    let kind: Kind
    let file: URL
}

enum Preview {
    case thumbnail(CGImage)
    case peaks([Float])
}

enum Failure: Error { case invalidImage, invalidAudio, unexpectedFootage }

func thumbnail(_ file: URL) throws -> Preview {
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: 240
    ]
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
          image.width == 240, image.height == 135 else { throw Failure.invalidImage }
    return .thumbnail(image)
}

func waveform(_ file: URL) throws -> Preview {
    let input = try AVAudioFile(forReading: file)
    guard let block = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 4096),
          let samples = block.floatChannelData?[0], input.length > 0 else { throw Failure.invalidAudio }
    var bins = [Float](repeating: 0, count: 128)
    let total = Int(input.length)
    var position = 0
    while position < total {
        try input.read(into: block)
        guard block.frameLength > 0 else { throw Failure.invalidAudio }
        for j in 0..<Int(block.frameLength) {
            let index = (position + j) * bins.count / total
            bins[index] = max(bins[index], abs(samples[j]))
        }
        position += Int(block.frameLength)
    }
    guard bins.allSatisfy({ $0 > 0 }) else { throw Failure.invalidAudio }
    return .peaks(bins)
}

struct Queue {
    var cache = [Int: Preview]()
    var completed = [Int]()
    var pending = ArraySlice<Asset>()
    var hits = 0
    var cancelled = 0

    mutating func display(_ catalog: [Asset], range: Range<Int>, ahead: Int) {
        cancelled += pending.count
        let materials = catalog.filter { $0.kind != .footage }
        pending = materials[range.lowerBound..<min(range.upperBound + ahead, materials.count)]
    }

    mutating func process(_ count: Int) throws {
        for _ in 0..<count {
            guard let item = pending.popFirst() else { break }
            if cache[item.id] != nil {
                hits += 1
                continue
            }
            cache[item.id] = try autoreleasepool {
                switch item.kind {
                case .image: return try thumbnail(item.file)
                case .audio: return try waveform(item.file)
                case .footage: throw Failure.unexpectedFootage
                }
            }
            completed.append(item.id)
        }
    }
}

func peak() -> Double {
    var stats = rusage()
    precondition(getrusage(RUSAGE_SELF, &stats) == 0)
    return Double(stats.ru_maxrss) / 1_048_576
}

func measure(_ name: String, _ task: () throws -> Void) rethrows {
    let start = DispatchTime.now().uptimeNanoseconds
    try task()
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    print(name, String(format: "%.3f ms, process peak %.1f MiB", ms, peak()))
}

let root = URL(fileURLWithPath: CommandLine.arguments[1])
var catalog = [Asset]()
for i in 0..<10_000 {
    // 非表示の撮影映像を通常素材の間にも差し込む。読み込めば必ずテストが失敗する。
    if i.isMultiple(of: 5) {
        catalog.append(Asset(id: -1 - i, kind: .footage, file: root.appendingPathComponent("excluded.mov")))
    }
    let image = i.isMultiple(of: 2)
    let name = String(format: "%02d", (i / 2) % 24) + (image ? ".jpg" : ".wav")
    catalog.append(Asset(id: i, kind: image ? .image : .audio, file: root.appendingPathComponent(name)))
}

var queue = Queue()
print("rows", catalog.count, String(format: "initial peak %.1f MiB", peak()))
try measure("first") {
    queue.display(catalog, range: 0..<24, ahead: 12)
    try queue.process(24)
}
precondition(queue.completed == Array(0..<24) && queue.pending.count == 12)
try measure("repeat") {
    queue.display(catalog, range: 0..<24, ahead: 12)
    try queue.process(24)
}
precondition(queue.hits == 24 && queue.completed.count == 24)
try measure("scroll") {
    queue.display(catalog, range: 48..<72, ahead: 12)
    try queue.process(4)
    queue.display(catalog, range: 9_960..<9_984, ahead: 12)
    try queue.process(24)
}
let expected = Array(0..<24) + Array(48..<52) + Array(9_960..<9_984)
precondition(queue.completed == expected && queue.cancelled == 56)
precondition(queue.cache.count == 52 && queue.pending.count == 12)
print("PASS  completed 52, reused 24, skipped 56 (32 on fast scroll), footage 0")
