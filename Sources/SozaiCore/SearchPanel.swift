import Foundation

// 旧版の保存形式と検索パネルで表せる条件。式の最上位の AND だけをパネルに反映する。
struct SearchPanel: Codable, Sendable {
    var text = ""
    var type: MediaType?
    var favoritesOnly = false
    var inbox: InboxFilter?
    // missingSource は式の保存に対応する前の検索にも含まれる。
    private var missingSource = false
    private var otherMissing: Set<MaterialField>?
    var missingFields: Set<MaterialField> {
        get { (otherMissing ?? []).union(missingSource ? [.source] : []) }
        set {
            missingSource = newValue.contains(.source)
            otherMissing = newValue.subtracting([.source])
        }
    }
    var takeMark: TakeMark?
    var atLeast: Double?
    var shorterThan: Double?
    var resolutions: Set<VideoResolution>?
    var sort: LibrarySort?
    var materialFolder: String?
    var workFilter: WorkFilter?
    var usage: UsageFilter?
    var needsLicense: Bool?
    var uncheckedPlatform: Platform?
    var expression: String?
    var companionFilters: Set<CompanionFilter>?

    enum Control: CaseIterable {
        case type, favorites, missing, inbox, usage, license, mark, work, platform, length, resolution, companion
    }

    func token(_ control: Control) -> String? {
        switch control {
        case .companion:
            let tokens = (companionFilters ?? []).map(\.token).sorted()
            return tokens.isEmpty ? nil : tokens.joined(separator: " ")
        case .type: return type.map { "type:" + $0.rawValue }
        case .favorites: return favoritesOnly ? "is:star" : nil
        case .missing:
            let tokens = missingFields.map { "-has:" + $0.rawValue }.sorted()
            return tokens.isEmpty ? nil : tokens.joined(separator: " ")
        case .inbox: return inbox.map { $0 == .retired ? "is:pending" : "is:latest" }
        case .usage:
            switch usage {
            case .recent: return "is:recent"
            case .used: return "is:used"
            case .unused: return "is:unused"
            case nil: return nil
            }
        case .license: return needsLicense == true ? "is:unchecked" : nil
        case .mark:
            switch takeMark {
            case .blank: return "is:unmarked"
            case .rejected: return "is:ng"
            case .excludingRejected: return "-is:ng"
            case nil: return nil
            }
        case .work:
            switch workFilter {
            case .candidates: return "is:candidate"
            case .review: return "is:review"
            case .noHistory: return "is:nohistory"
            case .noProject: return "is:noproject"
            case nil: return nil
            }
        case .platform:
            return SearchPredicate.platforms.first { $0.value == uncheckedPlatform }.map { "platform:" + $0.key }
        case .length:
            let start = MediaTime.input(atLeast), end = MediaTime.input(shorterThan)
            if atLeast != nil && shorterThan != nil { return "duration:\(start)s..\(end)s" }
            if atLeast != nil { return "duration:>=\(start)s" }
            return shorterThan == nil ? nil : "duration:<\(end)s"
        case .resolution:
            guard let resolutions, !resolutions.isEmpty else { return nil }
            let choices = resolutions.map {
                "resolution:" + ($0 == .unknown ? "unknown" : "\($0.width)x\($0.height)")
            }.sorted()
            return choices.count == 1 ? choices[0] : "(" + choices.joined(separator: " || ") + ")"
        }
    }

    func composing(_ words: String) -> String {
        let tokens = Control.allCases.compactMap(token)
        guard !tokens.isEmpty else { return words }
        return (tokens + (words.isEmpty ? [] : [words])).joined(separator: " ")
    }

    // 複数の条件が同じコントロールに対応しても、検索そのものは常に元の式で行う。
    mutating func project(_ node: SearchNode) -> Control? {
        switch node {
        case .term(_, .companion(let filter)):
            companionFilters = (companionFilters ?? []).union([filter])
            return .companion
        case .term(_, .has(let key)) where CompanionRole(rawValue: key) != nil:
            guard let filter = CompanionFilter(rawValue: key) else { return nil }
            companionFilters = (companionFilters ?? []).union([filter])
            return .companion
        case .term(_, .type(let media)): type = media; return .type
        case .not(.term(_, .has(let key))):
            guard let field = MaterialField(rawValue: key) else { return nil }
            missingFields.insert(field)
            return .missing
        case .not(.term(_, .state(.ng))): takeMark = .excludingRejected; return .mark
        case .term(_, .platform(let target)): uncheckedPlatform = target; return .platform
        case .term(_, .state(let state)):
            switch state {
            case .star: favoritesOnly = true; return .favorites
            case .unchecked: needsLicense = true; return .license
            case .latest: inbox = .latest; return .inbox
            case .recent: usage = .recent; return .usage
            case .used: usage = .used; return .usage
            case .unused: usage = .unused; return .usage
            case .ng: takeMark = .rejected; return .mark
            case .unmarked: takeMark = .blank; return .mark
            case .candidate: workFilter = .candidates; return .work
            case .review: workFilter = .review; return .work
            case .nohistory: workFilter = .noHistory; return .work
            case .noproject: workFilter = .noProject; return .work
            }
        case .term(_, .number("duration", let test)):
            if test.op == ">=" {
                atLeast = max(atLeast ?? 0, test.value)
                if let upper = test.upper { shorterThan = min(shorterThan ?? upper, upper) }
            } else if test.op == "<" {
                shorterThan = min(shorterThan ?? test.value, test.value)
            } else { return nil }
            return .length
        case .term(_, .resolution(let size)):
            resolutions = [size]
            return .resolution
        case .any(let nodes):
            var sizes = Set<VideoResolution>()
            for child in nodes {
                guard case .term(_, .resolution(let size)) = child else { return nil }
                sizes.insert(size)
            }
            resolutions = sizes
            return .resolution
        default: return nil
        }
    }
}
