import Foundation

/// 素材情報のうち、空欄にできる入力欄。検索式とパネルで同じキーを使う。
public enum MaterialField: String, CaseIterable, Codable, Sendable {
    case source, author, tag, date, memo, title, niconico, credit

    var materialsOnly: Bool {
        switch self {
        case .title, .niconico, .credit: true
        default: false
        }
    }
}

struct SearchRow {
    let item: Asset
    let duration: Double?
    let info: SearchFileInfo?
    var resolution: VideoResolution? { item.take?.resolution ?? info?.resolution }
    let activeVersion: Int64?
    private var confirmedCompanions: [CompanionRelation] {
        item.confirmedCompanions(preferredVersion: activeVersion)
    }

    func hasCompanion(_ role: CompanionRole) -> Bool {
        confirmedCompanions.contains { $0.role == role }
    }

    private var speech: [String] {
        guard hasCompanion(.txt), let body = item.speech.body else { return [] }
        return [body]
    }

    func values(_ field: String?) -> [String] {
        switch field {
        case "name": return [item.displayName]
        case "file": return [item.filename] + item.versions.map { $0.video.lastPathComponent }
        case "ext": return [item.file.pathExtension]
        case "path": return [item.file.path]
        case "title": return [item.title]
        case "niconico": return item.posting.ids
        case "credit": return item.posting.wordings
        case "tag": return item.tagList
        case "note": return [item.note]
        case "memo": return [item.note, item.take?.label.note ?? "", item.work?.memo ?? ""]
        case "speech": return speech
        case "author": return [item.author]
        case "source": return [item.source]
        case "work": return item.appearances.map(\.title)
        case "date": return [item.acquired]
        default:
            var words = [item.filename, item.media.name, item.title, item.tags,
                         item.author, item.source, item.acquired, item.note]
            for project in item.audioProjects {
                words += [project.file.lastPathComponent, project.format.rawValue, project.production]
            }
            if let work = item.work {
                words += [work.name, work.memo, work.project]
                words += item.versions.flatMap { [$0.name, $0.video.lastPathComponent] }
            }
            if let take = item.take {
                words += [take.label.name, take.label.note]
                words += (take.resolution ?? .unknown).terms
            }
            return words + speech + confirmedCompanions.compactMap { $0.file?.lastPathComponent }
        }
    }
}

enum SearchState: String, CaseIterable {
    case star, used, unused, recent, latest, ng, unmarked, unchecked
    case candidate, review, nohistory, noproject

    func available(in library: Library) -> Bool {
        switch self {
        case .star: true
        case .used, .unused, .recent, .unchecked: library != .works
        case .latest: library == .materials
        case .ng, .unmarked: library == .footage
        case .candidate, .review, .nohistory, .noproject: library == .works
        }
    }

    func matches(_ item: Asset) -> Bool {
        guard available(in: item.library) else { return false }
        return switch self {
        case .star: item.favorite
        case .used: UsageFilter.used.matches(item)
        case .unused: UsageFilter.unused.matches(item)
        case .recent: UsageFilter.recent.matches(item)
        case .latest: InboxFilter.latest.matches(item)
        case .ng: TakeMark.rejected.matches(item)
        case .unmarked: TakeMark.blank.matches(item)
        case .unchecked: item.reviewState != .checked
        case .candidate: WorkFilter.candidates.matches(item)
        case .review: WorkFilter.review.matches(item)
        case .nohistory: WorkFilter.noHistory.matches(item)
        case .noproject: WorkFilter.noProject.matches(item)
        }
    }
}

enum SearchPredicate: Sendable {
    case text(String?, String, exact: Bool)
    case pastedSize(String, [String])
    case type(MediaType)
    case state(SearchState)
    case has(String)
    case companion(CompanionFilter)
    case platform(Platform)
    case resolution(VideoResolution)
    case standard(String)
    case number(String, SearchNumber)
    case date(String, String, exact: Bool)
    case creditRequired(Bool)

    static let fields = ["type", "ext", "name", "file", "path", "tag", "memo", "author", "source", "work",
                         "date", "title", "note", "niconico", "credit", "creditrequired", "duration", "size", "width", "height", "resolution", "count", "is", "has", "platform", "speech", "companion"]
    static let metadataPresence = MaterialField.allCases.map(\.rawValue) + ["work"]
    static let presence = metadataPresence + CompanionRole.allCases.map(\.rawValue)
    static let platforms: [String: Platform] = ["youtube": .youtube, "niconico": .niconico, "x": .x]

    init(_ key: String?, value: String, exact: Bool) throws {
        guard let key else { self = .text(nil, value, exact: false); return }
        let lower = value.folding(options: .widthInsensitive, locale: nil).lowercased()
        let invalid = SearchProblem("\(key): の値を確認してください")
        switch key {
        case "type":
            guard let type = MediaType(rawValue: lower) else { throw invalid }
            self = .type(type)
        case "is":
            if lower == "pending" {
                throw SearchProblem("is:pending は廃止されました。-has:tag など、探したい項目の条件に変更してください。")
            }
            guard let state = SearchState(rawValue: lower) else { throw invalid }
            self = .state(state)
        case "has":
            guard Self.presence.contains(lower) else { throw invalid }
            self = .has(lower)
        case "companion":
            guard let filter = CompanionFilter(rawValue: lower), filter.role == nil else { throw invalid }
            self = .companion(filter)
        case "platform":
            guard let platform = Self.platforms[lower] else { throw invalid }
            self = .platform(platform)
        case "resolution":
            if lower == "unknown" { self = .resolution(.unknown) }
            else if ["4k", "hd", "fhd"].contains(lower) { self = .standard(lower) }
            else {
                let parts = lower.split(omittingEmptySubsequences: false) { $0 == "x" || $0 == "×" }
                guard parts.count == 2, let w = Int(parts[0]), let h = Int(parts[1]), w > 0, h > 0 else { throw invalid }
                self = .resolution(VideoResolution(width: w, height: h))
            }
        case "duration", "size", "width", "height", "count":
            guard let number = SearchNumber(key: key, source: lower) else { throw invalid }
            self = .number(key, number)
        case "creditrequired":
            guard ["yes", "no"].contains(lower) else { throw invalid }
            self = .creditRequired(lower == "yes")
        case "date":
            let (op, date) = SearchNumber.comparison(lower)
            let full = date + (date.count == 4 ? "-01-01" : date.count == 7 ? "-01" : "")
            guard [4, 7, 10].contains(date.count), (try? AssetField.acquired.normalized(full)) == full,
                  !exact || date.count == 10 else { throw invalid }
            self = .date(op, date, exact: exact)
        case "ext": self = .text(key, lower.hasPrefix(".") ? String(lower.dropFirst()) : lower, exact: true)
        default:
            guard Self.fields.contains(key) else { throw SearchProblem("不明な検索項目 \(key): です。文字として探すには引用符で囲みます") }
            self = .text(key, value, exact: exact)
        }
    }

    func matches(_ row: SearchRow) -> Bool {
        let item = row.item
        switch self {
        case .type(let type): return item.media == type
        case .state(let state): return state.matches(item)
        case .has(let key):
            if let filter = CompanionFilter(rawValue: key), filter.role != nil {
                return filter.matches(item, preferredVersion: row.activeVersion)
            }
            if MaterialField(rawValue: key)?.materialsOnly == true && item.library != .materials { return false }
            return row.values(key).contains { value in value.contains { !$0.isWhitespace } }
        case .companion(let filter): return filter.matches(item, preferredVersion: row.activeVersion)
        case .platform(let platform): return item.versions.contains { $0.checks[platform]?.needsReview == true }
        case .resolution(let size): return (row.resolution ?? .unknown) == size
        case .standard(let label): return row.resolution?.terms.contains { $0.lowercased() == label } == true
        case .creditRequired(let required):
            return item.library != .works && item.posting.creditRequirement.choice == required
        case .date(let op, let date, let exact):
            guard !item.acquired.isEmpty else { return false }
            if exact {
                guard (try? AssetField.acquired.normalized(item.acquired)) == item.acquired else { return false }
                return SearchNumber.compare(item.acquired, op, date)
            }
            return SearchNumber.compare(String(item.acquired.prefix(date.count)), op, date)
        case .number(let field, let number):
            if field == "count" && item.library == .works { return false }
            let value: Double? = switch field {
            case "duration": [.video, .audio].contains(item.media) ? row.duration : nil
            case "size": (item.take?.bytes ?? row.info?.bytes).map(Double.init)
            case "width": row.resolution.map { Double($0.width) }
            case "height": row.resolution.map { Double($0.height) }
            default: Double(Set(item.appearances.map(\.work)).count)
            }
            return value.map(number.matches) ?? false
        case .pastedSize(let normal, let words):
            let terms = item.library == .footage ? [normal] : words
            return terms.allSatisfy { SearchPredicate.text(nil, $0, exact: false).matches(row) }
        case .text(let field, let term, let exact):
            let options: String.CompareOptions = [.caseInsensitive, .widthInsensitive]
            return row.values(field).contains { word in
                if word.isEmpty { return false }
                return exact ? word.compare(term, options: options) == .orderedSame
                             : word.range(of: term, options: options) != nil
            }
        }
    }
}

struct SearchNumber: Sendable {
    let op: String
    let value: Double
    let upper: Double?

    static func comparison(_ text: String) -> (String, String) {
        let op = [">=", "<=", ">", "<"].first(where: text.hasPrefix) ?? ""
        return (op, String(text.dropFirst(op.count)))
    }

    static func compare<T: Comparable>(_ a: T, _ op: String, _ b: T) -> Bool {
        switch op {
        case ">=": a >= b
        case "<=": a <= b
        case ">": a > b
        case "<": a < b
        default: a == b
        }
    }

    init?(key: String, source: String) {
        func parse(_ token: String) -> Double? {
            let unit = String(token.reversed().prefix(while: \.isLetter).reversed())
            let digits = String(token.dropLast(unit.count))
            if key == "duration" {
                guard ["", "s", "m"].contains(unit), let seconds = MediaTime.seconds(digits) else { return nil }
                let result = unit == "m" ? seconds * 60 : seconds
                return result.isFinite ? result : nil
            }
            if key == "size" {
                let units = ["": 1.0, "b": 1, "kb": 1e3, "mb": 1e6, "gb": 1e9]
                guard let factor = units[unit], let size = Double(digits), size >= 0, (size * factor).isFinite else { return nil }
                return size * factor
            }
            guard let value = Int(token), value >= 0 else { return nil }
            return Double(value)
        }
        let (op, text) = Self.comparison(source)
        let range = text.components(separatedBy: "..")
        guard let first = parse(range[0]) else { return nil }
        if range.count == 1 {
            self.op = op
            upper = nil
        } else {
            guard range.count == 2, op.isEmpty, let last = parse(range[1]), last > first else { return nil }
            self.op = ">="
            upper = last
        }
        value = first
    }

    func matches(_ number: Double) -> Bool {
        Self.compare(number, op, value) && (upper.map { number < $0 } ?? true)
    }
}
