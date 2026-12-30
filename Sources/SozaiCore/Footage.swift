import AVFoundation

public struct TakeLabel: Codable, Equatable, Sendable {
    public var name = ""
    public var note = ""
    public init() {}
}

public struct TakeInfo: Equatable, Codable, Sendable {
    public let recorded: Date?
    public let duration: Double?
    public internal(set) var resolution: VideoResolution? = nil
    public internal(set) var label = TakeLabel()
    public internal(set) var rejected = false
    let modified: Date?
    let bytes: Int?
    private enum CodingKeys: CodingKey { case recorded, duration, resolution, modified, bytes }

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
        let saved = try takeRecords()
        var changes = [Int64: TakeInfo]()
        var items = result.items
        for i in items.indices {
            try Task.checkCancellation()
            let id = items[i].id
            let old = saved[id]
            if result.state == .ready {
                let value = try await TakeInfo.read(items[i].file, previous: old)
                if old != value { changes[id] = value }
            } else if old == nil {
                // 解析前にドライブを外してもメモを残せる。次の接続時に解析する。
                changes[id] = TakeInfo(recorded: nil, duration: nil, modified: nil, bytes: nil)
            }
            items[i].take = changes[id] ?? old
        }
        if !changes.isEmpty { try saveTakes(changes, metadataOnly: true) }
        return ScanResult(state: result.state, items: TakeGroup.organize(items).flatMap(\.items),
                          transferContext: result.transferContext, trashConflicts: result.trashConflicts)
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
