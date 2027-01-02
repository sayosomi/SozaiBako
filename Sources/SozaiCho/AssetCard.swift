import SozaiCore
import SwiftUI

/// グループの開閉・編集は、原本のクリックとドラッグを受ける領域の外に置く。
struct AssetCard: View {
    let item: Asset
    let active: Bool
    let grid: Bool
    let compact: Bool
    @ObservedObject var model: LibraryModel
    let colors: Palette
    let drag: DragSource
    let activate: () -> Void
    let select: () -> Void

    private var groupTitle: String? {
        guard let projection = model.materialProjection, let group = projection.headers[item.id],
              projection.collapsed[item.id] != nil || group.active.count == 1 else { return nil }
        return group.title
    }

    var title: String { groupTitle ?? (grid ? item.displayName : item.rowTitle) }

    var body: some View {
        if grid {
            tile.overlay(alignment: .bottomTrailing) {
                groupControls.padding(.trailing, 4).padding(.bottom, 26)
            }
        } else {
            HStack(spacing: 6) {
                rowContent
                groupControls
            }
            .padding(10).background(colors.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(active ? colors.accent : colors.border,
                                                                      lineWidth: active ? 2 : 1))
        }
    }

    @ViewBuilder
    private var rowContent: some View {
        if model.materialProjection?.isUnavailable(item) == true {
            fileRow
        } else if MediaType(item.file) == .audio {
            SoundRow(item: item, title: title, active: active, multiple: model.selection.multiple, colors: colors,
                     preview: model.preview, revision: model.revision, drag: drag, activate: activate, select: select)
        } else if MediaType(item.file) == .video {
            VideoRow(item: item, title: title, active: active, multiple: model.selection.multiple, colors: colors,
                     preview: model.preview, revision: model.revision, drag: drag,
                     compact: compact, activate: activate, select: select)
        } else {
            fileRow
        }
    }

    @ViewBuilder
    private var groupControls: some View {
        if let projection = model.materialProjection, let group = projection.memberships[item.id] {
            VStack(alignment: .trailing, spacing: 0) {
                if groupTitle == nil {
                    HStack(spacing: 4) {
                        if group.representative?.id == item.id { Text("代表").foregroundStyle(colors.blue) }
                        if !projection.matching.contains(item.id) { Text("非一致").foregroundStyle(colors.warning) }
                        Text(group.title).foregroundStyle(colors.secondary).truncationMode(.middle)
                    }
                    .font(.caption2).lineLimit(1).frame(maxWidth: MediaType(item.file) == .video ? 76 : 112, alignment: .trailing)
                    .help(group.title)
                }
                if projection.headers[item.id] != nil {
                    groupButtons(group, projection: projection)
                        .frame(maxWidth: MediaType(item.file) == .video ? 76 : nil, alignment: .trailing)
                }
            }
            .background(colors.surface, in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private func groupButtons(_ group: MaterialGroupSnapshot, projection: MaterialGroupProjection) -> some View {
        let count = group.active.count
        let pending = group.record.members.count - count
        let matches = projection.matchedMembers(group)
        let expanded = count > 1 && projection.expanded.contains(group.record.id)
        let action = expanded ? "グループを折りたたむ" : "グループを展開"
        let label = matches == count ? "\(count)件" : "\(matches)/\(count)件一致"
        let hint = [group.title, label, pending > 0 ? "復元待ち等 \(pending)件" : nil,
                    projection.collapsed[item.id].map { "ドラッグ1件・一括操作 \($0.count)件" }]
            .compactMap { $0 }.joined(separator: "\n")
        return HStack(spacing: 2) {
            Button { model.openMaterialGroup(group) } label: {
                Image(systemName: "ellipsis.circle").foregroundStyle(colors.secondary)
                    .frame(width: 24, height: 26).contentShape(Rectangle())
            }
            .accessibilityLabel("素材グループを編集").help("グループ名・代表を編集")
            Button { model.toggleMaterialGroup(group) } label: {
                HStack(spacing: 4) {
                    ViewThatFits(in: .horizontal) {
                        Text(label)
                        Text(matches == count ? "\(count)" : "\(matches)/\(count)")
                    }
                    .font(.caption.weight(.medium)).monospacedDigit().lineLimit(1)
                    Image(systemName: expanded ? "chevron.down" : "chevron.right").font(.caption.bold())
                }
                .padding(.horizontal, 7).frame(height: 26)
                .foregroundStyle(colors.blue)
                .background(colors.blue.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .disabled(count < 2)
            .accessibilityLabel(action).accessibilityValue(hint).help(action + "\n" + hint)
        }
        .buttonStyle(.plain).disabled(model.busy)
    }

    private var tile: some View {
        Button(action: activate) {
            VStack(spacing: 6) {
                Group {
                    if model.originalUnavailable(item) {
                        colors.raised.overlay { Text("原本不在").foregroundStyle(colors.secondary) }
                    } else {
                        Picture(file: item.file, colors: colors, requireCanonical: item.library == .footage).id(model.revision)
                    }
                }
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(RoundedRectangle(cornerRadius: 9)
                        .strokeBorder(active ? colors.accent : colors.border, lineWidth: active ? 2 : 1))
                    .overlay(alignment: .topTrailing) {
                        if model.selection.multiple {
                            SelectionCheck(active: active, colors: colors).padding(7)
                        } else if active {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.accent)
                                .background(colors.base, in: Circle()).padding(7)
                        }
                    }
                HStack(spacing: 4) {
                    if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                    Text(title).lineLimit(1).truncationMode(.middle)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .help(groupTitle ?? item.file.lastPathComponent)
        .overlay { drag }
    }

    private var fileRow: some View {
        let type = MediaType(item.file)
        let unavailable = model.materialProjection?.isUnavailable(item) == true
        return Button(action: activate) {
            HStack(spacing: 11) {
                if unavailable {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(colors.warning)
                        .frame(width: 40, height: 40)
                } else if type == .image {
                    Group {
                        if model.originalUnavailable(item) { Image(systemName: "photo").foregroundStyle(colors.secondary) }
                        else { Picture(file: item.file, colors: colors, requireCanonical: item.library == .footage).id(model.revision) }
                    }.frame(width: 40, height: 40)
                } else {
                    Image(systemName: type.icon).font(.title3)
                        .frame(width: 40, height: 40).foregroundStyle(type.tint(colors))
                        .background(colors.raised, in: RoundedRectangle(cornerRadius: 8))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if unavailable {
                        Text("原本不在・未接続").font(.caption).foregroundStyle(colors.warning).lineLimit(1)
                    } else if type == .project, let source = item.audioProjects.first {
                        Text(source.label).font(.caption).foregroundStyle(colors.secondary).lineLimit(1)
                    } else {
                        Text(item.library == .footage && type == .image ? "写真" : type.name).font(.caption).foregroundStyle(colors.secondary)
                    }
                }
                Spacer()
                if item.favorite { Image(systemName: "star.fill").foregroundStyle(colors.accent) }
                if model.selection.multiple { SelectionCheck(active: active, colors: colors) }
                else if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(colors.accent) }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(active ? .isSelected : [])
        .overlay { drag }
    }
}
