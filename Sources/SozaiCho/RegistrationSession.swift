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
        if let folder = items.first?.file.deletingLastPathComponent(),
           folder.path != root, items.allSatisfy({ $0.file.deletingLastPathComponent() == folder }) {
            form.name = folder.lastPathComponent
            form.grouped = items.count > 1
        }
    }

    var selected: [Asset] { assets.filter { selection.selected.contains($0.id) } }

    var suggestions: [String] {
        let options = choices.suggestions(newTag, recent: recentTags)
        let partial = choices.counts.filter { $0.value < assets.count }.keys.sorted()
        let more = newTag.isEmpty ? partial : partial.filter { $0.localizedCaseInsensitiveContains(newTag) }
        return Array((more + options.recent + options.more).filter { !form.tags.contains($0) }.prefix(6))
    }

    func add(_ tag: String) {
        form.add(tag)
        newTag = ""
    }
}

struct RegistrationNotice: View {
    @ObservedObject var model: LibraryModel
    @ObservedObject var keys: KeyController
    let colors: Palette

    var body: some View {
        if let paused = model.paused {
            HStack {
                Text("下書き · \(paused.selection.selected.count) 件選択").lineLimit(1)
                Spacer()
                Button("下書きを破棄") { model.paused = nil }.help("素材は登録待ちに残ります")
                Button("再開") { model.beginRegistration(resume: true) }.foregroundStyle(colors.purple)
            }.font(.callout).disabled(model.busy)
        } else if model.query.inbox != nil || !model.arrivals.isEmpty {
            let pending = model.query.inbox != nil
            let count = model.batchItems.count
            if count > 0 {
                HStack(spacing: 8) {
                    Text(pending ? "\(count) 件が登録待ち" : "\(count) 件を取り込みました")
                        .lineLimit(1).foregroundStyle(colors.blue)
                    Spacer(minLength: 0)
                    if !pending { Button("あとで") { Task { await model.deferIntake() } } }
                    Button("まとめて登録") { model.beginRegistration() }
                        .help(keys.help("まとめて登録", .openWork)).fontWeight(.semibold).foregroundStyle(colors.base)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(colors.purple, in: RoundedRectangle(cornerRadius: 6))
                }.font(.callout).disabled(model.busy)
            }
        }
    }
}
