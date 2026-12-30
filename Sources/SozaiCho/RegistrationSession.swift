import SozaiCore
import SwiftUI

@MainActor
final class RegistrationSession: ObservableObject, Identifiable {
    let assets: [Asset]
    let choices: TagChoices
    @Published var selection: RegistrationSelection
    @Published var form = Registration()
    @Published var cursor = 0
    @Published var newTag = ""
    @Published var recent = [SourcePair]()
    @Published var recentTags = [String]()
    @Published var saving = false
    @Published var error: String?
    @Published var editing = false
    @Published var jump: AssetField?

    init(_ items: [Asset], among library: [Asset], root: String?) {
        assets = items.sorted { $0.file.path.localizedStandardCompare($1.file.path) == .orderedAscending }
        selection = RegistrationSelection(assets)
        choices = TagChoices(items, among: library)

    }

    var selected: [Asset] { assets.filter { selection.selected.contains($0.id) } }

    var suggestions: [String] {
        let options = choices.suggestions(newTag, recent: recentTags)
        let partial = choices.counts.filter { $0.value < assets.count }.keys.sorted()
        let more: [String]
        if newTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { more = partial }
        else if let tokens = TagText.input(newTag), tokens.count == 1 {
            more = partial.filter { $0.localizedCaseInsensitiveContains(tokens[0]) }
        } else { more = [] }
        var seen = form.tags
        return Array((more + options.recent + options.more).filter {
            guard !TagText.contains(seen, equivalentTo: $0) else { return false }
            seen.append($0)
            return true
        }.prefix(6))
    }

    func addInput() {
        guard form.add(newTag, resolving: choices.canonical) else { return }
        newTag = ""
    }

    var formForSave: Registration? {
        guard TagText.input(newTag) != nil else { return nil }
        var result = form
        result.add(newTag, resolving: choices.canonical)
        return result
    }

    func choose(_ tag: String) {
        form.addTag(tag)
        newTag = ""
    }
}
