import AVFoundation
import ImageIO

public struct TakeLabel: Codable, Equatable, Sendable {
    public var name = ""
    public var note = ""
    public init() {}
}

public enum PhotoDateSource: String, Codable, Sendable {
    case exif, fileCreated, fileModified, unknown

    public var label: String {
        switch self {
        case .exif: "撮影日時"
        case .fileCreated: "ファイル作成日時"
        case .fileModified: "ファイル更新日時"
        case .unknown: "撮影日時不明"
        }
    }
}

public struct TakeInfo: Equatable, Codable, Sendable {
    public let recorded: Date?
    public let duration: Double?
    public internal(set) var resolution: VideoResolution? = nil
    public internal(set) var label = TakeLabel()
    public internal(set) var rejected = false
    let modified: Date?
    let bytes: Int?
    public internal(set) var photoDateSource: PhotoDateSource? = nil
    private enum CodingKeys: CodingKey { case recorded, duration, resolution, modified, bytes, photoDateSource }

    static func read(_ file: URL, previous: Self?) async throws -> Self {
        let fileInfo = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        if let previous, let date = fileInfo?.contentModificationDate, previous.modified == date,
           previous.bytes == fileInfo?.fileSize, previous.duration != nil, previous.resolution != nil { return previous }
        let video = AVURLAsset(url: file)
        let length = try? await video.load(.duration).seconds
        var resolution: VideoResolution?
        if let track = try? await video.loadTracks(withMediaType: .video).first {
            resolution = try? await VideoResolution.read(track)
        }
        var date: Date?
        if let creation = try? await video.load(.creationDate) {
            date = try? await creation.load(.dateValue)
            if date == nil, let value = try? await creation.load(.stringValue) {
                date = ISO8601DateFormatter().date(from: value)
            }
        }
        try Task.checkCancellation()
        return Self(recorded: date, duration: length.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                    resolution: resolution, label: previous?.label ?? TakeLabel(), rejected: previous?.rejected ?? false,
                    modified: fileInfo?.contentModificationDate, bytes: fileInfo?.fileSize)
    }

    /// 写真には動画のデコーダを使わず、EXIFの撮影日時と静止画の寸法だけを取得する。
    static func readPhoto(_ file: URL, previous: Self?) throws -> Self {
        try Task.checkCancellation()
        guard OriginalFiles.readableCanonical(file) else { throw CocoaError(.fileReadUnknown) }
        let info = try file.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .fileSizeKey])
        if let previous, previous.photoDateSource != nil,
           let modified = info.contentModificationDate, let bytes = info.fileSize,
           previous.modified == modified, previous.bytes == bytes { return previous }
        var date: Date?, resolution: VideoResolution?
        if let source = CGImageSourceCreateWithURL(file as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
           let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] {
            if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any],
               let text = exif[kCGImagePropertyExifDateTimeOriginal as String] as? String {
                date = photoDate(text, offset: exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String)
            }
            if let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
               let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
               width > 0, height > 0 {
                let orientation = properties[kCGImagePropertyOrientation as String] as? Int ?? 1
                resolution = (5...8).contains(orientation) ? VideoResolution(width: height, height: width) :
                    VideoResolution(width: width, height: height)
            }
        }
        let kind: PhotoDateSource
        if date != nil { kind = .exif }
        else if let created = info.creationDate { date = created; kind = .fileCreated }
        else if let modified = info.contentModificationDate { date = modified; kind = .fileModified }
        else { kind = .unknown }
        try Task.checkCancellation()
        return Self(recorded: date, duration: nil, resolution: resolution,
                    label: previous?.label ?? TakeLabel(), rejected: false,
                    modified: info.contentModificationDate, bytes: info.fileSize, photoDateSource: kind)
    }

    static func photoDate(_ text: String, offset: String?) -> Date? {
        var zone = TimeZone.current
        if let offset {
            let parts = offset.dropFirst().split(separator: ":")
            guard let sign = offset.first, sign == "+" || sign == "-", offset.count == 6,
                  parts.count == 2, parts.allSatisfy({ $0.count == 2 }), let hours = Int(parts[0]), let minutes = Int(parts[1]),
                  (0...23).contains(hours), (0...59).contains(minutes),
                  let supplied = TimeZone(secondsFromGMT: (sign == "-" ? -1 : 1) * (hours * 3600 + minutes * 60))
            else { return nil }
            zone = supplied
        }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.timeZone = zone
        format.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = format.date(from: text), format.string(from: date) == text else { return nil }
        return date
    }

}

public struct TakeGroup: Identifiable, Sendable {
    public let id: Int64
    public let start: Date?
    public let label: TakeLabel
    public private(set) var items: [Asset]

    public var dateLabel: String {
        guard let start else { return "撮影日時不明" }
        return start.formatted(.dateTime.year().month().day().hour().minute().locale(Locale(identifier: "ja_JP")))
    }

    /// 日付の新しいグループから表示し、グループ内の連番は撮影順で渡す。
    public static func organize(_ items: [Asset], calendar: Calendar = .current) -> [Self] {
        let photos = items.filter { $0.media == .image }
        let videos = items.filter { $0.media != .image }
        // 写真を追加しても既存映像の区切り・共通メモ範囲を組み替えない。
        guard !photos.isEmpty, !videos.isEmpty else { return organizeKind(items, calendar: calendar) }
        let grouped = organizeKind(videos, calendar: calendar) + organizeKind(photos, calendar: calendar)
        return grouped.enumerated().sorted {
            let a = $0.element.start ?? .distantPast, b = $1.element.start ?? .distantPast
            return a == b ? $0.offset < $1.offset : a > b
        }.map(\.element)
    }

    public var photos: Bool { items.first?.media == .image }

    private static func organizeKind(_ items: [Asset], calendar: Calendar) -> [Self] {
        let sorted = items.sorted {
            let a = $0.take?.recorded ?? .distantFuture, b = $1.take?.recorded ?? .distantFuture
            if a != b { return a < b }
            return $0.file.path.localizedStandardCompare($1.file.path) == .orderedAscending
        }
        var dated = [Self](), unknown = [Self]()
        for item in sorted {
            let label = item.take?.label ?? TakeLabel()
            let date = item.take?.recorded
            let new = Self(id: item.id, start: date, label: label, items: [item])
            guard let date else {
                if unknown.last?.label == label { unknown[unknown.count - 1].items.append(item) }
                else { unknown.append(new) }
                continue
            }
            if dated.last?.label == label, let previous = dated.last?.items.last?.take?.recorded,
               calendar.isDate(previous, inSameDayAs: date), date.timeIntervalSince(previous) <= 30 * 60 {
                dated[dated.count - 1].items.append(item)
            } else { dated.append(new) }
        }
        return dated.reversed() + unknown
    }
}

extension Catalog {
    func prepareTakes(_ result: ScanResult) async throws -> ScanResult {
        let scope = try folders()
        let saved = try takeRecords()
        var changes = [Int64: TakeInfo]()
        var items = result.items
        for i in items.indices {
            try Task.checkCancellation()
            let id = items[i].id
            let old = saved[id]
            let photo = items[i].media == .image
            if result.isReady(items[i]) {
                let value: TakeInfo
                if photo {
                    // 列挙直後の消失・切断では既存の撮影情報を保持する。
                    value = (try? TakeInfo.readPhoto(items[i].file, previous: old)) ??
                        old ?? TakeInfo(recorded: nil, duration: nil, modified: nil, bytes: nil, photoDateSource: .unknown)
                    try Task.checkCancellation()
                } else { value = try await TakeInfo.read(items[i].file, previous: old) }
                if old != value { changes[id] = value }
            } else if old == nil {
                // 解析前にドライブを外してもメモを残せる。次の接続時に解析する。
                changes[id] = TakeInfo(recorded: nil, duration: nil, modified: nil, bytes: nil,
                                       photoDateSource: photo ? .unknown : nil)
            }
            items[i].take = changes[id] ?? old
        }
        guard try folders() == scope else { throw CancellationError() }
        if !changes.isEmpty { try saveTakes(changes, metadataOnly: true) }
        return ScanResult(state: result.state, items: TakeGroup.organize(items).flatMap(\.items),
                          transferContext: result.transferContext, trashConflicts: result.trashConflicts, rootStates: result.rootStates)
    }

    public func updateGroup(_ ids: [Int64], label: TakeLabel) throws {
        let records = try takeRecords()
        var updates = [Int64: TakeInfo]()
        for id in ids {
            guard var info = records[id] else { throw CatalogError.unknownRecord }
            info.label = label
            updates[id] = info
        }
        try saveTakes(updates, metadataOnly: false)
    }
}

public extension KeyAction {
    /// 見出しごとに改行されるグリッドで、隣の行の同じ列（なければ行末）に移動する。
    func adjacentTake(from index: Int, columns: Int, groupSizes: [Int]) -> Int? {
        let down = self == .down || self == .extendDown
        guard down || self == .up || self == .extendUp else { return nil }
        let width = max(1, columns)
        var base = 0
        var previous: Range<Int>?
        var wanted: Int?
        for size in groupSizes where size > 0 {
            let end = base + size
            for start in stride(from: base, to: end, by: width) {
                let row = start..<min(start + width, end)
                if let wanted { return min(start + wanted, row.upperBound - 1) }
                if row.contains(index) {
                    let column = index - start
                    if down { wanted = column }
                    else if let previous { return min(previous.lowerBound + column, previous.upperBound - 1) }
                    else { return index }
                }
                previous = row
            }
            base = end
        }
        return index
    }
}
