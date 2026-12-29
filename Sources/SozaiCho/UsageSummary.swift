import SozaiCore
import SwiftUI

struct UsageSummary: View {
    let history: UsageHistory
    let colors: Palette

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(history.summary, systemImage: "clock")
            if let warning = history.warning { Text(warning).foregroundStyle(colors.warning) }
            group("使用素材", history.used)
            group("要確認", history.pending)
        }.font(.callout)
    }

    @ViewBuilder
    private func group(_ title: String, _ items: [SourceUse]) -> some View {
        if !items.isEmpty {
            DisclosureGroup(title + " \(items.count) 件") {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.name + (item.count > 1 ? " ×\(item.count)" : ""))
                            .lineLimit(2).truncationMode(.middle).help(item.path ?? "")
                        if let reason = item.reason { Text(reason).foregroundStyle(colors.warning).font(.caption) }
                        if let library = item.library { Text(library.title).foregroundStyle(colors.secondary).font(.caption) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                }
            }
        }
    }
}
