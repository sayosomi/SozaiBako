import AppKit
import SozaiCore
import SwiftUI

@main
@MainActor
struct NativeDetailsNavigationCheck {
    static func main() async throws {
        _ = NSApplication.shared
        // The ordinary application entry point is not linked; only a synthetic ledger and its own watched folder.
        let root = FileManager.default.temporaryDirectory.appending(path:"sozai-detail-model-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let originals = root.appending(path:"materials")
        try FileManager.default.createDirectory(at:originals,withIntermediateDirectories:true)
        for name in ["a.png","b.png","c.png"] { try Data("synthetic".utf8).write(to:originals.appending(path:name)) }
        let locations = StorageLocations(supportRoot:root.appending(path:"support"),cacheRoot:root.appending(path:"cache"))
        let db = try Catalog(locations:locations)
        var folders = LibraryFolders(); try folders.choose(originals,for:.materials); try await db.save(folders)
        let first = try await db.scan(.materials).items
        let a = first.first { $0.file.lastPathComponent == "a.png" }!
        let b = first.first { $0.file.lastPathComponent == "b.png" }!
        let c = first.first { $0.file.lastPathComponent == "c.png" }!
        let source = "https://example.invalid/only-b"
        try await db.edit([b.id],changes:[.source:source,.tags:"match",.author:"作者"])
        try await db.edit([c.id],changes:[.author:"作者"])
        _ = try await db.createMaterialGroup(members:[a.id,b.id],representative:a.id)
        let model = LibraryModel(locations:locations)
        defer { model.stopObserving() }
        await model.open()
        precondition(model.errorMessage == nil && model.items.count == 3)
        let prior = "tag:=match -is:star"
        model.query.expression = prior
        precondition(model.visible.map(\.id) == [a.id] && model.chosen.map(\.id) == [b.id])
        precondition(RegisteredMaterialDetails.individual(in:.materials,selection:model.selection,
            visible:model.visible,projection:model.materialProjection) == nil)
        model.toggleMaterialGroup(model.materialProjection!.groups[0])
        model.selection.select(b.id,in:model.visible)
        let item = RegisteredMaterialDetails.individual(in:.materials,selection:model.selection,
            visible:model.visible,projection:model.materialProjection)!
        precondition(item.id == b.id)
        let details = RegisteredMaterialDetails(item)
        let author = details.fields.first { $0.label == "作者・配布者" }!.values[0]
        let link = details.fields.first { $0.label == "配布元 URL" }!.values[0]
        var opened: [URL] = [], copied: [String] = []
        let view = RegisteredDetailFields(snapshot:details,colors:Palette(scheme:.light),search: { value in
            precondition(model.followDetail(details,value:value))
        },open: { value in
            precondition(model.currentRegisteredDetails(details)?.contains(value) == true)
            opened.append(value.url!)
        },copy: { value in
            precondition(model.currentRegisteredDetails(details)?.contains(value) == true)
            copied.append(value.text)
        })
        view.activate(author)
        precondition(model.query.expression == author.search && model.canGoBack)
        precondition(model.materialProjection!.matching == Set([b.id,c.id]) && model.selected?.id == b.id)
        view.activate(link)
        view.copyValue(link)
        precondition(opened.map(\.absoluteString) == [source] && copied == [source] && model.query.expression == author.search)
        view.searchValue(link)
        precondition(model.query.expression == link.search && model.materialProjection!.matching == [b.id])
        // Change visibility after following; actual Back restores the earlier expansion and exact selected member.
        model.toggleMaterialGroup(model.materialProjection!.groups[0])
        precondition(model.materialProjection!.collapsed[a.id] != nil)
        await model.goBack()
        precondition(model.query.expression == author.search && model.materialProjection!.matching == Set([b.id,c.id]))
        precondition(model.materialProjection!.expanded.contains(model.materialProjection!.groups[0].record.id) && model.selected?.id == b.id)
        await model.goBack()
        precondition(model.query.expression == prior && model.selected?.id == b.id && !model.canGoBack)
        model.toggleMultipleSelection()
        precondition(model.currentRegisteredDetails(details) == nil && !model.followDetail(details,value:author))
        precondition(model.query.expression == prior && !model.canGoBack && model.preview.file == nil)
        print("PASS actual LibraryModel + production detail action component: exact replacement, separate URL/open and copy, Back restores expanded member and prior query, stale multi-selection refused")
    }
}
