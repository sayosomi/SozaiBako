import SozaiCore
import SwiftUI

extension CompanionFilter {
    var icon: String {
        switch self {
        case .txt: "text.alignleft"
        case .lab, .xml, .drt: "doc.on.doc"
        case .none: "doc"
        case .review: "exclamationmark.triangle"
        }
    }
}

extension InboxFilter {
    static let title = "新着"
    static let hint = "最後にまとめて見つかった素材です。新しい素材を検出すると入れ替わります。"
}

extension SideItem {
    func label(in screen: Library, book: SearchBook) -> String {
        switch self {
        case .library: "ライブラリ"
        case .kinds: "種類"
        case .searches: "保存した検索"
        case .companions: "付属ファイル"
        case .companion(let filter): filter.label(in: screen)
        case .saved(let id): book.entry(id)?.name ?? ""
        case .all: "すべての" + screen.title
        case .favorites: "お気に入り"
        case .mark(let mark): mark.rawValue
        case .work(let filter): filter.rawValue
        case .usage(let filter): filter.rawValue
        case .inbox: InboxFilter.title
        case .missing: "配布元未登録"
        case .kind(let type): screen == .footage && type == .image ? "写真" : screen == .footage && type == .video ? "映像" : type.name
        }
    }
}

@MainActor
final class SidebarSettings: ObservableObject {
    private let key = "sidebar.layout"
    @Published var editing = false
    @Published var searching = false
    @Published private(set) var book = SearchBook()
    private let bookKey = "library.searches"
    private(set) var readFailed = false

    func store(_ changed: SearchBook) throws {
        if readFailed { throw CocoaError(.fileReadCorruptFile) }
        let data = try JSONEncoder().encode(changed)
        UserDefaults.standard.set(data, forKey: bookKey)
        book = changed
    }
    var frames = [SideItem: CGRect]()
    @Published var layout: SidebarLayout {
        didSet {
            if let data = try? JSONEncoder().encode(layout) { UserDefaults.standard.set(data, forKey: key) }
        }
    }

    init() {
        layout = UserDefaults.standard.data(forKey: key).flatMap {
            try? JSONDecoder().decode(SidebarLayout.self, from: $0)
        } ?? SidebarLayout()
        if let data = UserDefaults.standard.data(forKey: bookKey) {
            do { book = try JSONDecoder().decode(SearchBook.self, from: data) }
            catch { readFailed = true }
        }
    }

    func entries(_ group: SideItem? = nil, in screen: Library, all: Bool = false) -> [SideItem] {
        let list: [SideItem]
        switch group {
        case nil: list = [.library, .kinds, .companions, .searches]
        case .searches: list = book.entries.map { .saved($0.id) }
        case .companions: list = CompanionFilter.allCases.map(SideItem.companion)
        case .library: list = [.all, .inbox(.latest), .favorites, .missing] + UsageFilter.allCases.map(SideItem.usage) + TakeMark.allCases.map(SideItem.mark) + WorkFilter.allCases.map(SideItem.work)
        case .kinds: list = [MediaType.image, .audio, .video, .timeline, .project].map(SideItem.kind)
        default: list = []
        }
        return layout.arranged(list, visibleOnly: !all).filter { entry in
            if case .kind(let type) = entry, screen == .footage { return [.image, .video].contains(type) }
            if entry == .kinds, screen == .footage { return true }
            if case .companion(let filter) = entry { return all || filter.available(in: screen) }
            if case .usage = entry { return all || screen != .works }
            if case .work = entry { return all || screen == .works }
            if case .mark = entry { return all || screen == .footage }
            if case .saved(let id) = entry { return all || book.entry(id)?.library == screen }
            return screen == .materials || [.library, .all, .favorites, .searches, .companions].contains(entry)
        }
    }
}

struct SidebarEditor: View {
    @ObservedObject var settings: SidebarSettings
    @GestureState private var dropTarget: SideItem?

    private func drag(_ item: SideItem, in list: [SideItem]) -> some Gesture {
        func target(_ point: CGPoint) -> SideItem? {
            list.first { settings.frames[$0]?.insetBy(dx: 0, dy: -2).contains(point) == true }
        }
        return DragGesture(minimumDistance: 3, coordinateSpace: .named("sidebarRows"))
            .updating($dropTarget) { value, state, _ in state = target(value.location) }
            .onEnded { value in
                guard let end = target(value.location) else { return }
                settings.layout.move(item, to: end, among: list)
            }
    }

    var body: some View {
        let groups = settings.entries(in: .materials, all: true)
        VStack(alignment: .leading, spacing: 14) {
            Text("左パネルの設定").font(.title2.bold())
            Text("使う項目にチェックを付けてください。左のつまみを移動先の行にドラッグするか、右の矢印で順番を変えられます。")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(groups, id: \.self) { group in
                        let items = settings.entries(group, in: .materials, all: true)
                        row(group, in: groups).padding(.top, 6)
                        ForEach(items, id: \.self) { item in
                            row(item, in: items).padding(.leading, 22)
                        }
                    }
                }
                .padding(.horizontal, 4).coordinateSpace(name: "sidebarRows")
            }
            HStack {
                Button("標準に戻す") { settings.layout = SidebarLayout() }
                Spacer()
                Button("完了") { settings.editing = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 436, height: 522).buttonStyle(.automatic)
    }

    private func row(_ item: SideItem, in list: [SideItem]) -> some View {
        let label: String
        if case .saved(let id) = item, let search = settings.book.entry(id) {
            label = search.library.title + " · " + search.name
        } else if item == .companion(.none) {
            label = "付属なし／動画のみ"
        } else { label = item.label(in: .materials, book: settings.book) }
        let visible = Binding(get: { !settings.layout.hidden.contains(item) }, set: { visible in
            if visible { settings.layout.hidden.remove(item) } else { settings.layout.hidden.insert(item) }
        })
        let index = list.firstIndex(of: item) ?? 0
        return HStack(spacing: 9) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                .frame(width: 25, height: 28).contentShape(Rectangle())
                .gesture(drag(item, in: list))
            Toggle(label, isOn: visible).toggleStyle(.checkbox).lineLimit(1).help(label)
                .fontWeight(item.parent == nil ? .bold : .regular)
            Spacer()
            ForEach([-1, 1], id: \.self) { delta in
                let position = index + delta
                Button {
                    guard list.indices.contains(position) else { return }
                    settings.layout.move(item, to: list[position], among: list)
                } label: {
                    Image(systemName: delta < 0 ? "chevron.up" : "chevron.down").frame(width: 15)
                }
                .accessibilityLabel(label + (delta < 0 ? "を上へ" : "を下へ"))
                .disabled(!list.indices.contains(position))
            }
        }
        .padding(.horizontal, 6)
        .background(item.parent == nil ? Color.secondary.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6)
            .strokeBorder(dropTarget == item ? Color.accentColor : .clear, lineWidth: 2)
            .allowsHitTesting(false))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("sidebarRows")) } action: { frame in
            settings.frames[item] = frame
        }
    }
}
