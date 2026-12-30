import AppKit
import SozaiCore
import SwiftUI

@main
@MainActor
struct NativeContextMenuCheck {
    static func main() async throws {
        // No normal application or window is started. Menus are intercepted before AppKit presents them.
        _ = NSApplication.shared
        var presented: [NSMenu] = []
        var invoked: [FileContextAction] = []
        var activated = 0, drags = 0, failures = 0
        var name = "snapshot A"
        let view = FileDragView(frame: CGRect(x: 0,y: 0,width: 200,height: 60))
        view.presentContextMenu = { menu, _, _ in presented.append(menu) }
        let identity = DragSource.Identity(library: .materials, asset: 1, original: nil, compact: true, multiple: false)
        view.updateSource(DragSource(identity: identity, files: { drags += 1; return [] }, failure: { failures += 1 },
                                     click: { _ in activated += 1 }, contextMenu: {
            FileMenuPresentation(title: name, actions: FileContextAction.fileActions + [.details,.trash]) { invoked.append($0) }
        }))
        func event(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = [], point: CGPoint = CGPoint(x: 10,y: 10)) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                               context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        // Existing primary gesture is cancelled by a secondary click even if a release arrives afterwards.
        view.mouseDown(with: event(.leftMouseDown))
        view.rightMouseDown(with: event(.rightMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
        precondition(presented.count == 1 && activated == 0 && drags == 0 && failures == 0)
        precondition(presented[0].items.first?.title == "snapshot A")
        precondition(presented[0].items.filter { !$0.isSeparatorItem }.dropFirst().map(\.title) ==
            (FileContextAction.fileActions + [.details,.trash]).map(\.rawValue))
        print("PASS native right click cancels previous primary gesture, no playback/drag")
        name = "snapshot B"
        view.mouseDown(with: event(.leftMouseDown, flags: .control))
        view.mouseDragged(with: event(.leftMouseDragged, flags: .control, point: CGPoint(x: 80,y: 10)))
        view.mouseUp(with: event(.leftMouseUp, flags: .control))
        precondition(presented.count == 2 && presented[1].items.first?.title == "snapshot B")
        precondition(activated == 0 && drags == 0 && failures == 0 && invoked.isEmpty)
        print("PASS control click native menu, no playback/drag/action")
        let chosen = presented[1].items.first { $0.title == FileContextAction.openDefault.rawValue }!
        precondition(NSApp.sendAction(chosen.action!, to: chosen.target, from: chosen))
        await Task.yield()
        precondition(invoked == [.openDefault])
        print("PASS native selected command only")
        view.mouseDown(with: event(.leftMouseDown))
        view.mouseUp(with: event(.leftMouseUp))
        precondition(activated == 1 && presented.count == 2)
        print("PASS ordinary primary click preserved")
        let button = ContextMenuButtonView(frame: CGRect(x: 0,y: 0,width: 25,height: 28))
        var footerMenus: [NSMenu] = []
        var footerRequests = 0
        button.presentMenu = { menu, _ in footerMenus.append(menu) }
        button.presentation = {
            footerRequests += 1
            return FileMenuPresentation(title: name, actions: FileContextAction.fileActions + [.details,.trash]) { invoked.append($0) }
        }
        button.isEnabled = false
        button.showMenu(nil)
        precondition(footerRequests == 0 && footerMenus.isEmpty)
        button.isEnabled = true
        button.showMenu(nil)
        precondition(footerRequests == 1 && footerMenus.count == 1 && footerMenus[0].items.first?.title == "snapshot B")
        precondition(footerMenus[0].items.map(\.title) == presented[1].items.map(\.title))
        name = "snapshot C"
        button.showMenu(nil)
        precondition(footerMenus.last?.items.first?.title == "snapshot C" && invoked == [.openDefault])
        print("PASS native footer zero disabled, fresh selection, same commands, cancel no action")
        let attachment = FileMenuPresentation(title: "voice.txt", actions: FileContextAction.fileActions) { invoked.append($0) }
        precondition(attachment.nativeMenu().items.dropFirst().map(\.title) == FileContextAction.fileActions.map(\.rawValue))
        print("PASS detail attachment menu contains file actions only")
        let root = FileManager.default.temporaryDirectory.appending(path: "sozai-native-group-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let materials = root.appending(path: "materials", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: materials, withIntermediateDirectories: true)
        for filename in ["representative.png", "second.jpg", "third.psd"] {
            try Data("synthetic".utf8).write(to: materials.appending(path: filename))
        }
        let db = try Catalog(locations: StorageLocations(supportRoot: root, cacheRoot: root))
        var folders = LibraryFolders(); try folders.choose(materials, for: .materials); try await db.save(folders)
        let scan = try await db.scan(.materials)
        let rows = MaterialGroupProjection(items: scan.items, groups: scan.materialGroups, query: LibraryQuery())
        var selection = AssetSelection(); selection.setMultiple(true, in: rows.rows); selection.selectGroup(rows.rows)
        let request = BodyFileContext(library: .materials, selection: selection, visible: rows.rows, projection: rows)!
        precondition(request.actions.contains(.createGroup))
        var groupedActions: [FileContextAction] = []
        let groupMenu = FileMenuPresentation(title: request.title, actions: request.actions) { groupedActions.append($0) }.nativeMenu()
        let create = groupMenu.items.first { $0.title == FileContextAction.createGroup.rawValue }!
        precondition(groupedActions.isEmpty && NSApp.sendAction(create.action!, to: create.target, from: create))
        await Task.yield()
        precondition(groupedActions == [.createGroup])
        _ = try await db.createMaterialGroup(members: scan.items.map(\.id), representative: scan.items[0].id)
        let groupedScan = try await db.scan(.materials)
        let grouped = MaterialGroupProjection(items: groupedScan.items, groups: groupedScan.materialGroups, query: LibraryQuery())
        selection.selectGroup(grouped.rows)
        let selectedGroup = BodyFileContext(library: .materials, selection: selection, visible: grouped.rows, projection: grouped)!
        precondition(selectedGroup.entries.count == 3 && !selectedGroup.actions.contains(.createGroup) && selectedGroup.actions.contains(.manageGroup))
        let groupActions = FileMenuPresentation(title: selectedGroup.title, actions: selectedGroup.actions) { groupedActions.append($0) }.nativeMenu()
        let edit = groupActions.items.first { $0.title == FileContextAction.manageGroup.rawValue }!
        precondition(NSApp.sendAction(edit.action!, to: edit.target, from: edit))
        await Task.yield()
        precondition(groupedActions == [.createGroup, .manageGroup])
        print("PASS native grouping menus route exact selected create/manage commands without duplicate membership")
        let original = try await db.materialGroups().first!
        var settings: MaterialGroupSnapshot?
        var immediate: Task<EditReceipt?, Error>?
        func route(_ request: BodyFileContext, _ projection: MaterialGroupProjection, _ action: FileContextAction) {
            guard let intent = request.materialGroupIntent(for: action, projection: projection) else {
                preconditionFailure("group menu intent missing")
            }
            switch intent {
            case .settings(let group): settings = group
            case .immediate(let edit): immediate = Task { try await db.applyMaterialGroupImmediateEdit(edit) }
            }
        }
        // Footer menu: actual AppKit action dispatch must route dissolve directly to one transaction, never settings.
        let removalButton = ContextMenuButtonView(frame: CGRect(x: 0,y: 0,width: 25,height: 28))
        var removalMenu: NSMenu?
        removalButton.isEnabled = true
        removalButton.presentation = { FileMenuPresentation(title: selectedGroup.title, actions: selectedGroup.actions) {
            route(selectedGroup, grouped, $0)
        } }
        removalButton.presentMenu = { menu, _ in removalMenu = menu }
        removalButton.showMenu(nil)
        precondition(settings == nil && immediate == nil)
        let dissolve = removalMenu!.items.first { $0.title == FileContextAction.dissolveGroup.rawValue }!
        precondition(NSApp.sendAction(dissolve.action!, to: dissolve.target, from: dissolve))
        await Task.yield()
        precondition(settings == nil && immediate != nil)
        let receipt = try await immediate!.value!
        let dissolved = try await db.materialGroups()
        precondition(dissolved.isEmpty)
        try await db.undoEdit(receipt)
        let undoGroup = try await db.materialGroups()
        precondition(undoGroup == [original])
        print("PASS native footer dissolve executes immediately, no settings, undo restores")
        // Expanded right-click: only the real selected representative is removed; remaining group survives.
        let expandedScan = try await db.scan(.materials)
        let expanded = MaterialGroupProjection(items: expandedScan.items, groups: expandedScan.materialGroups,
                                               query: LibraryQuery(), expanded: [original.id])
        selection.selectGroup(expanded.rows.filter { $0.id == original.representative })
        let child = BodyFileContext(library: .materials, row: original.representative, selection: selection,
                                    visible: expanded.rows, projection: expanded)!
        settings = nil; immediate = nil
        view.updateSource(DragSource(identity: identity, files: { [] }, failure: {}, contextMenu: {
            FileMenuPresentation(title: child.title, actions: child.actions) { route(child, expanded, $0) }
        }))
        view.rightMouseDown(with: event(.rightMouseDown))
        let childMenu = presented.last!
        let remove = childMenu.items.first { $0.title == FileContextAction.removeFromGroup.rawValue }!
        precondition(NSApp.sendAction(remove.action!, to: remove.target, from: remove))
        await Task.yield()
        precondition(settings == nil && immediate != nil)
        let childReceipt = try await immediate!.value!
        let remaining = try await db.materialGroups().first!
        precondition(remaining.members == original.members.filter { $0 != original.representative })
        try await db.undoEdit(childReceipt)
        let restoredGroup = try await db.materialGroups()
        precondition(restoredGroup == [original])
        print("PASS native expanded individual removal is immediate and undo restores")
        // Both collapsed material selection and multi-footage use one native information action.
        let footage = root.appending(path: "footage", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: footage, withIntermediateDirectories: true)
        for name in ["one.mp4", "two.mov"] {
            try Data("synthetic".utf8).write(to: footage.appending(path: name))
        }
        try folders.choose(footage, for: .footage); try await db.save(folders)
        let shots = try await db.scan(.footage).items
        precondition(shots.count == 2)
        var shotSelection = AssetSelection()
        shotSelection.setMultiple(true, in: shots); shotSelection.selectGroup(shots)
        let shotRequest = BodyFileContext(library: .footage, selection: shotSelection, visible: shots)!
        let currentGroupedScan = try await db.scan(.materials)
        let currentGrouped = MaterialGroupProjection(items: currentGroupedScan.items, groups: currentGroupedScan.materialGroups, query: LibraryQuery())
        selection.selectGroup(currentGrouped.rows)
        let groupRequest = BodyFileContext(library: .materials, selection: selection, visible: currentGrouped.rows, projection: currentGrouped)!
        for (request, expectedCount) in [(shotRequest, 2), (groupRequest, 3)] {
            var commands: [FileContextAction] = []
            let menu = FileMenuPresentation(title: request.title, actions: request.actions) { commands.append($0) }.nativeMenu()
            let entries = menu.items.filter { $0.title == FileContextAction.editInfo.rawValue }
            precondition(request.entries.count == expectedCount && entries.count == 1)
            precondition(NSApp.sendAction(entries[0].action!, to: entries[0].target, from: entries[0]))
            await Task.yield()
            precondition(commands == [.editInfo])
            precondition(KeyAction.materialInfo.materialDetail(in: request.library, count: expectedCount) == .edit(.title))
            precondition(KeyAction.materialLicense.materialDetail(in: request.library, count: expectedCount) == .license)
        }
        print("PASS native grouped and multi-footage selection expose one information edit; E/L retain routes")
        // Render the production SwiftUI control, without opening a window or actual app.
        for scheme in [ColorScheme.light, .dark] {
            for required in [false, true] {
                func rendered(_ selected: Bool) -> Data? {
                    let renderer = ImageRenderer(content:
                        CreditRequirementButton(required: required, selected: selected, choose: {})
                            .frame(width: 100, height: 40)
                            .environment(\.colorScheme, scheme))
                    return renderer.cgImage?.dataProvider?.data as Data?
                }
                let selected = rendered(true), unselected = rendered(false)
                precondition(selected?.isEmpty == false && unselected?.isEmpty == false && selected != unselected)
            }
        }
        print("PASS production credit buttons render distinct selected/unselected appearances in light and dark")
        let tagTarget = currentGroupedScan.items[0]
        let tagSession = TagSession([tagTarget], among: currentGroupedScan.items)
        let coordinator = TagSearch.Coordinator(tagSession)
        let tagField = NSTextField(), fieldEditor = NSTextView()
        func enterTags(_ text: String) {
            tagField.stringValue = text
            coordinator.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: tagField))
            precondition(coordinator.control(tagField, textView: fieldEditor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        }
        enterTags(#"BGM 静か　春 "two words" 春"#)
        precondition(tagSession.query.isEmpty && tagSession.edit.adding == ["BGM","静か","春","two words"])
        enterTags("春 BGM bgm ＢＧＭ")
        precondition(tagSession.edit.adding == ["BGM","静か","春","two words"])
        enterTags(#""未完"#)
        precondition(tagSession.query == #""未完"# && tagSession.edit.adding.count == 4)
        print("PASS native tag field Return adds all space-separated and quoted tags, deduplicates and retains invalid draft")
        let registration = RegistrationSession([tagTarget], among: currentGroupedScan.items, root: nil)
        registration.newTag = #"BGM 静か　春 "two words" 春"#
        registration.addInput()
        precondition(registration.form.tags == ["BGM","静か","春","two words"] && registration.newTag.isEmpty)
        registration.newTag = "bgm ＢＧＭ"
        registration.addInput()
        precondition(registration.form.tags == ["BGM","静か","春","two words"])
        registration.choose("old multiword")
        precondition(registration.form.tags.last == "old multiword")
        registration.newTag = "追加　タグ"
        precondition(registration.formForSave?.tags.suffix(2) == ["追加","タグ"])
        registration.newTag = #""未完"#
        precondition(registration.formForSave == nil)
        print("PASS registration uses the same parser for explicit Add/Return and pending input on Save, exact candidate preserved")
        let urlText = "https://example.invalid/detail"
        try await db.edit([tagTarget.id], changes:[.source:urlText,.tags:"two words, 春",.note:"line 1\nline 2"])
        let detailAssets = try await db.assets(in:.materials)
        let detailAsset = detailAssets.first { $0.id == tagTarget.id }!
        let details = RegisteredMaterialDetails(detailAsset)
        let sourceValue = details.fields.first { $0.label == "配布元 URL" }!.values[0]
        let tagValue = details.fields.first { $0.label == "タグ" }!.values[0]
        var opened: [URL] = [], searched: [String] = [], copied: [String] = []
        let viewFields = RegisteredDetailFields(snapshot:details,colors:Palette(scheme:.light),search: { value in
            searched.append(details.query(for:value)!.expression)
        },open: { value in opened.append(value.url!) },copy: { value in copied.append(value.text) })
        // 既定ブラウザへ送る関数の代わりに記録のみ。実ネットワークや一般クリップボードは使わない。
        viewFields.activate(sourceValue)
        viewFields.searchValue(sourceValue)
        viewFields.activate(tagValue)
        viewFields.copyValue(tagValue)
        precondition(opened.map(\.absoluteString) == [urlText])
        precondition(searched == [sourceValue.search!,tagValue.search!] && copied == ["two words"])
        for expression in searched {
            var query = LibraryQuery(); query.expression = expression
            precondition(query.problem == nil && query.results(in:detailAssets).map(\.id) == [tagTarget.id])
        }
        let rendered = ImageRenderer(content:viewFields.frame(width:246))
        precondition(rendered.cgImage != nil)
        print("PASS production registered detail view separates URL open, exact search and copy; full fields render offscreen")
    }
}
