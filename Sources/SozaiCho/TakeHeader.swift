import SozaiCore
import SwiftUI

@MainActor
final class GroupSession: ObservableObject, Identifiable {
    let group: TakeGroup
    @Published var label: TakeLabel
    @Published var saving = false
    @Published var error: String?

    init(_ group: TakeGroup) {
        self.group = group
        label = group.label
    }
}

struct TakeHeader: View {
    let section: VisibleTakes
    private var group: TakeGroup { section.group }
    @ObservedObject var model: LibraryModel
    let colors: Palette

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                if !group.label.name.isEmpty { Text(group.label.name).font(.headline).lineLimit(1) }
                Text((group.photos ? "写真 · " : "映像 · ") + group.dateLabel).font(.callout.bold()).foregroundStyle(colors.blue)
            }
            Spacer(minLength: 4)
            Button {
                model.selection.selectGroup(section.items)
            } label: {
                Text("\(section.items.count) " + (group.photos ? "枚" : "本") + "を選択").font(.caption).foregroundStyle(colors.blue)
            }.help("表示中のテイクをこのグループからまとめて選択")
            Button {
                model.preview.stop()
                model.groupSession = GroupSession(group)
            } label: {
                Image(systemName: "pencil").frame(width: 26, height: 26).foregroundStyle(colors.accent)
            }.disabled(model.busy).accessibilityLabel(group.dateLabel + " のグループを編集")
        }
        .padding(.top, 9)
    }
}

struct GroupEditor: View {
    @ObservedObject var session: GroupSession
    @ObservedObject var model: LibraryModel
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("撮影グループ").font(.title2.bold())
            Text("\(session.group.dateLabel)  ·  全 \(session.group.items.count) " + (session.group.photos ? "枚" : "本")).foregroundStyle(.secondary)
            TextField("グループ名", text: $session.label.name)
            TextField("共通メモ", text: $session.label.note, axis: .vertical).lineLimit(3...6)
            Text("検索で隠れているテイクも含め、グループ全体に保存します。個別メモはそのまま残ります。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error = session.error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("キャンセル") { model.groupSession = nil }.keyboardShortcut(.cancelAction)
                Button("保存") { Task { await model.saveGroup(session) } }
                    .disabled(model.busy || session.group.label == session.label).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 426).buttonStyle(.automatic).textFieldStyle(.roundedBorder)
        .disabled(session.saving).interactiveDismissDisabled(session.saving)
    }
}
