import SozaiCore
import SwiftUI

struct RegisteredDetailFields: View {
    let snapshot: RegisteredMaterialDetails
    let colors: Palette
    let search: (RegisteredMaterialDetails.Value) -> Void
    let open: (RegisteredMaterialDetails.Value) -> Void
    let copy: (RegisteredMaterialDetails.Value) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(snapshot.fields.indices, id: \.self) { index in
                let field = snapshot.fields[index]
                VStack(alignment: .leading, spacing: 5) {
                    Text(field.label).font(.caption).foregroundStyle(colors.secondary)
                    if field.values.isEmpty {
                        Text(field.emptyLabel).foregroundStyle(colors.secondary)
                    } else {
                        ForEach(field.values.indices, id: \.self) { index in
                            valueRow(field.values[index])
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    func activate(_ value: RegisteredMaterialDetails.Value) {
        guard snapshot.contains(value) else { return }
        if value.url != nil { open(value) }
        else if value.search != nil { search(value) }
    }

    func searchValue(_ value: RegisteredMaterialDetails.Value) {
        guard snapshot.query(for: value) != nil else { return }
        search(value)
    }

    func copyValue(_ value: RegisteredMaterialDetails.Value) {
        guard snapshot.contains(value) else { return }
        copy(value)
    }

    private func valueRow(_ value: RegisteredMaterialDetails.Value) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .top, spacing: 6) {
                if value.url != nil {
                    Button { activate(value) } label: {
                        Text(value.text).underline().foregroundStyle(colors.blue)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityLabel(value.text + " をブラウザで開く")
                    .help("ブラウザで開く")
                    Button { searchValue(value) } label: {
                        Image(systemName: "magnifyingglass").foregroundStyle(colors.blue)
                    }
                    .accessibilityLabel("同じ配布元 URL を検索")
                    .help("同じ配布元 URL を検索")
                } else if value.search != nil {
                    Button { activate(value) } label: {
                        HStack(alignment: .top, spacing: 4) {
                            Text(value.text).foregroundStyle(colors.blue)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: "magnifyingglass").font(.caption).foregroundStyle(colors.blue)
                        }
                    }
                    .accessibilityLabel(value.text + " と同じ値を検索")
                    .help("同じ値を検索")
                } else {
                    Text(value.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button { copyValue(value) } label: {
                    Image(systemName: "doc.on.doc").foregroundStyle(colors.secondary)
                }.accessibilityLabel("値をコピー").help("値をコピー")
            }
            if let annotation = value.annotation {
                Text(annotation).font(.caption).foregroundStyle(colors.secondary)
            }
        }
    }
}
