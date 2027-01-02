import Foundation

public enum TimelineScope: Sendable {
    case whole, frames(Range<Int64>), outputFrames(Double), unknown
}

public enum TimelineConcern: String, Codable, Sendable {
    case format = "未検証の形式"
    case state = "有効・無効が不明"
    case source = "参照先が不明"
    case effect = "複合クリップ・Fusion 等"
    case range = "書き出し範囲が不明"
    case overlap = "映像の重なり"
}

public struct TimelineClip: Equatable, Sendable {
    public let path: String?
    public let track: String
    public let start: Int64?
    public let end: Int64?
    public internal(set) var concern: TimelineConcern?
}

public struct TimelineReading: Equatable, Sendable {
    public let clips: [TimelineClip]
    public let disabled: Int
    public let outside: Int
}

/// 完成タイムラインの直下だけを調べる。プールやネストしたクリップを独立した使用とみなさない。
public enum TimelineReader {
    public static func read(_ file: URL, scope: TimelineScope = .whole) throws -> TimelineReading {
        guard file.isFileURL, file.pathExtension.lowercased() == "drt",
              (try? ExportStamp(file)) != nil else { throw TimelineError.invalidArchive }
        let archive = try TimelineArchive.contents(file)
        var media = Set<String>()
        for data in archive.pool {
            let (folder, _) = try documentRoot(data, named: "Sm2MpFolder")
            let clips = try folder.nodes(forXPath: ".//Sm2MpVideoClip | .//Sm2MpAudioClip")
            for case let clip as XMLElement in clips {
                guard let id = clip.attribute(forName: "DbId")?.stringValue, !id.isEmpty
                else { throw TimelineError.invalidArchive }
                media.insert(id)
            }
        }
        return try parse(archive.sequence, scope: scope, media: media)
    }

    private static func documentRoot(_ data: Data, named name: String) throws -> (XMLElement, Bool) {
        guard var xml = String(data: data, encoding: .utf8), !xml.contains("\0"),
              !xml.contains("<!DOCTYPE"), !xml.contains("<!ENTITY") else { throw TimelineError.invalidSequence }
        let known = ["20.3.1.", "20.3.2.", "21.2.2."].contains { xml.prefix(240).contains("<!--DbAppVer=\""+$0) }
        xml = xml.replacingOccurrences(of: "<ListMgt::", with: "<ListMgt__")
            .replacingOccurrences(of: "</ListMgt::", with: "</ListMgt__")
        guard let document = try? XMLDocument(xmlString: xml, options: [.nodeLoadExternalEntitiesNever]),
              let root = document.rootElement(), root.name == name else {
            throw TimelineError.invalidSequence
        }
        return (root, known)
    }

    static func parse(_ data: Data, scope: TimelineScope, media: Set<String>) throws -> TimelineReading {
        let (root, known) = try documentRoot(data, named: "Sm2SequenceContainer")
        var disabled = 0, outside = 0, tracks = 0, clips = [TimelineClip]()
        var beginning: Int64?, finish: Int64?, timingMissing = false
        for (kind, prefix) in [("Video","V"), ("Audio","A")] {
            for (index, wrapper) in try root.wrappers(kind + "TrackVec").enumerated() {
                try Task.checkCancellation()
                guard try wrapper.structuralChildren().count == 1,
                      let track = wrapper.single("Sm2TiTrack"), track.single("Items") != nil else {
                    throw TimelineError.invalidSequence
                }
                tracks += 1
                let flags = track.field("Flags")
                let label = prefix + String(index + 1)
                for entry in try track.wrappers("Items") {
                    let children = try entry.structuralChildren()
                    guard let item = children.first, children.count == 1 else { throw TimelineError.invalidSequence }
                    let state = item.field("Flags")
                    let start = Int64(item.field("Start"))
                    let end = start.flatMap { lower -> Int64? in
                        guard let length = Double(item.field("Duration")), length > 0, length.isFinite,
                              let count = Int64(exactly: length.rounded(.up)) else { return nil }
                        let (upper, overflow) = lower.addingReportingOverflow(count)
                        return overflow ? nil : upper
                    }
                    if let start, let end {
                        beginning = min(beginning ?? start, start)
                        finish = max(finish ?? end, end)
                    } else { timingMissing = true }
                    // タイトル等も尺には含むが、プールにない項目で使用件数や重なりを増やさない。
                    let type = item.field("PrettyType").lowercased()
                    guard type != "fusion title", media.contains(item.field("MediaRef")) else { continue }
                    if known && (["2","6"].contains(flags) || state == "2") { disabled += 1; continue }
                    if case .frames(let range) = scope, let start, let end, !range.overlaps(start..<end) {
                        outside += 1
                        continue
                    }
                    let path = item.field("MediaFilePath")
                    let issue: TimelineConcern?
                    if !known { issue = .format }
                    else if !["0","4"].contains(flags) || state != "0" { issue = .state }
                    else if item.name != "Sm2Ti" + kind + "Clip" || type.contains("fusion") ||
                        type.contains("compound") || type.contains("multicam") ||
                        item.elements(forName: "FusionComp").count > 0 { issue = .effect }
                    else if !path.hasPrefix("/") { issue = .source }
                    else if end == nil { issue = .range }
                    else { issue = nil }
                    clips.append(.init(path: path.isEmpty ? nil : path, track: label,
                                       start: start, end: end, concern: issue))
                }
            }
        }
        guard tracks > 0, known || !clips.isEmpty else { throw TimelineError.invalidSequence }
        let uncertain: Bool
        switch scope {
        case .unknown: uncertain = true
        case .outputFrames(let count):
            let span = Double(finish ?? 0) - Double(beginning ?? 0)
            uncertain = timingMissing || !count.isFinite || count <= 0 || abs(span - count) > 1
        case .whole, .frames: uncertain = false
        }
        if uncertain {
            for i in clips.indices where clips[i].concern == nil { clips[i].concern = .range }
        } else {
            flagOverlaps(&clips)
        }
        return TimelineReading(clips: clips, disabled: disabled, outside: outside)
    }

    private static func flagOverlaps(_ clips: inout [TimelineClip]) {
        let order = clips.indices.filter { clips[$0].track.hasPrefix("V") }.sorted {
            (clips[$0].start ?? .min) < (clips[$1].start ?? .min)
        }
        var latest: Int?
        for i in order {
            guard let start = clips[i].start, let end = clips[i].end else { continue }
            if let j = latest, let previousEnd = clips[j].end, previousEnd > start {
                if clips[j].concern == nil { clips[j].concern = .overlap }
                if clips[i].concern == nil { clips[i].concern = .overlap }
                if previousEnd >= end { continue }
            }
            latest = i
        }
    }
}

private extension XMLElement {
    func single(_ key: String) -> XMLElement? {
        let list = elements(forName: key)
        return list.count == 1 ? list.first : nil
    }

    func field(_ key: String) -> String { single(key)?.stringValue ?? "" }

    func structuralChildren() throws -> [XMLElement] {
        try (children ?? []).compactMap { node in
            if let child = node as? XMLElement { return child }
            if node.kind == .comment { return nil }
            if node.kind == .text && (node.stringValue ?? "").allSatisfy(\.isWhitespace) { return nil }
            throw TimelineError.invalidSequence
        }
    }

    func wrappers(_ key: String) throws -> [XMLElement] {
        let lists = elements(forName: key)
        guard lists.count <= 1 else { throw TimelineError.invalidSequence }
        let children = try lists.first?.structuralChildren() ?? []
        guard children.allSatisfy({ $0.name == "Element" }) else { throw TimelineError.invalidSequence }
        return children
    }
}
