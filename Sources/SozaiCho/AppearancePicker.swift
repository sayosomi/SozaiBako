import SozaiCore
import SwiftUI

@MainActor
final class AppearanceSession: ObservableObject, Identifiable {
    let title: String
    let links: [AppearanceInWork]
    @Published var selection: Int64?

    init(_ asset: Asset) {
        title = asset.rowTitle
        links = asset.appearances
        selection = links.first?.id
    }

    var selected: AppearanceInWork? { links.first { $0.id == selection } }
}

struct AppearancePicker: View {
    @ObservedObject var session: AppearanceSession
    @ObservedObject var model: LibraryModel
    let colors: Palette
    let open: (AppearanceInWork) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("使用作品").font(.title2.bold())
            Text(session.title).lineLimit(1).truncationMode(.middle)
            if session.links.isEmpty {
                Text("この素材を使った作品はまだ登録されていません。").foregroundStyle(.secondary)
            } else {
                List(session.links, selection: $session.selection) { link in
                    WorkLink(link: link, colors: colors, highlighted: focused && session.selection == link.id)
                        .padding(.vertical, 3).tag(link.id)
                }
                .focused($focused)
                .onAppear { focused = true }
                .frame(height: min(326, CGFloat(session.links.count) * 70 + 20))
                Text("↑ ↓ で版を選択　Return で作品へ移動").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("閉じる") { model.appearances = nil }.keyboardShortcut(.cancelAction)
                if !session.links.isEmpty {
                    Button("作品を開く") {
                        guard let link = session.selected, !model.busy else { return }
                        model.appearances = nil
                        open(link)
                    }.keyboardShortcut(.defaultAction).disabled(model.busy || session.selected == nil)
                }
            }
        }
        .padding(22).frame(width: 432).buttonStyle(.automatic)
    }
}
