import SozaiCore
import SwiftUI

struct UsageSummary: View {
    let history: UsageHistory
    let colors: Palette
    let follow: (Int64) -> Void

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
                        let name = item.name + (item.count > 1 ? " ×\(item.count)" : "")
                        if let asset = item.asset {
                            Button { follow(asset) } label: {
                                HStack {
                                    Text(name).lineLimit(2).truncationMode(.middle)
                                    Spacer(minLength: 4)
                                    Image(systemName: "arrow.up.right")
                                }.foregroundStyle(colors.blue).contentShape(Rectangle())
                            }.help("一覧で開く").accessibilityHint("一覧で開く")
                        } else {
                            Text(name).lineLimit(2).truncationMode(.middle).help(item.path ?? "")
                        }
                        if let reason = item.reason { Text(reason).foregroundStyle(colors.warning).font(.caption) }
                        if let library = item.library { Text(library.title).foregroundStyle(colors.secondary).font(.caption) }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
                }
            }
        }
    }
}
