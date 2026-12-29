import SozaiCore
import SwiftUI

struct InfoFields: View {
    @Binding var values: [AssetField: String]
    let recent: [SourcePair]
    let assets: [Asset]
    let filling: Bool
    let focus: AssetField?
    @FocusState private var focused: AssetField?
    private var sources: Int { assets.filter { $0.author.isEmpty && $0.source.isEmpty }.count }
    private var dates: Int { assets.filter { $0.acquired.isEmpty }.count }
    private var shoot: Bool { assets.first?.library == .footage }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !shoot {
                if !filling {
                    line(.title)
                    line(.tags)
                }
                if !recent.isEmpty {
                    Menu {
                        ForEach(recent, id: \.self) { pair in
                            Button(pair.author.isEmpty ? pair.url : pair.author + "  ·  " + pair.url) {
                                values[.source] = pair.url
                                values[.author] = pair.author
                            }
                        }
                    } label: { Label("最近使った配布元から入力", systemImage: "clock") }
                        .disabled(filling && sources == 0)
                }
                if filling {
                    Text("URL と作者が両方空欄の \(sources) 件、入手日が空欄の \(dates) 件に補完")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                line(.source).disabled(filling && sources == 0)
                line(.author).disabled(filling && sources == 0)
                HStack {
                    line(.acquired)
                    Button("今日") { values[.acquired] = InfoAssist.day(0) }
                    Button("昨日") { values[.acquired] = InfoAssist.day(-1) }
                }.disabled(filling && dates == 0)
            }
            line(.note)
            if !shoot {
                HStack(spacing: 5) {
                    ForEach(["冒頭に使う", "サムネ候補", "次回も使う"], id: \.self) { phrase in
                        Button("＋" + phrase) {
                            values[.note] = InfoAssist.append(phrase, to: values[.note] ?? "")
                        }
                    }
                }.controlSize(.small)
            }
        }.onAppear { focused = focus }
    }

    private func line(_ key: AssetField) -> some View {
        let title = filling && key == .note ? "メモを追記" : key.label
        let binding = Binding(get: { values[key] ?? "" }, set: { values[key] = $0 })
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).frame(width: 86, alignment: .leading)
            TextField(key.hint, text: binding, axis: key == .note ? .vertical : .horizontal)
                .lineLimit(key == .note ? 2...4 : 1...1)
                .textFieldStyle(.roundedBorder).accessibilityLabel(title)
                .focused($focused, equals: key)
        }
    }
}
