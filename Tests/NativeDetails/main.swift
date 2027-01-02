import AppKit
import AVFoundation
import ImageIO
import SozaiCore
import SwiftUI

@main
@MainActor
struct NativeDetailsNavigationCheck {
    static func groupUndo() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "sozai-history-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let originals = root.appending(path: "images")
        try fm.createDirectory(at: originals, withIntermediateDirectories: true)
        let locations = StorageLocations(supportRoot: root.appending(path: "support"), cacheRoot: root.appending(path: "cache"))
        let db = try Catalog(locations: locations)
        var folders = LibraryFolders()
        try folders.addMaterials([originals])
        try await db.save(folders)
        _ = try await db.scan(.materials)
        for file in ["first.png", "second.png", "independent.png"] {
            try Data("sample".utf8).write(to: originals.appending(path: file))
        }
        let model = LibraryModel(locations: locations)
        defer { model.stopObserving() }
        await model.open()
        model.stopObserving()
        let first = model.items.first { $0.file.lastPathComponent == "first.png" }!
        let second = model.items.first { $0.file.lastPathComponent == "second.png" }!
        let single = model.items.first { $0.file.lastPathComponent == "independent.png" }!
        var edit = TagEdit()
        edit.addTags(["手入力"])
        model.remember(try await db.applyTags(edit, to: [single])!, "残す")
        model.remember(try await db.applyTags(edit, to: [first])!, "後の一括変更に依存")
        var registration = Registration()
        registration.fields[.note] = "メモ"
        model.remember(try await db.registerBatch(registration, items: [second]), "まとめて入力")
        _ = try await db.saveFilenameTagRules([FilenameTagRule(pattern: "first", tags: ["自動"])], replacing: .empty)
        model.remember(try await db.applyFilenameTags(db.previewFilenameTags())!, "自動タグ")
        model.remember(try await db.createMaterialGroup(members: [first.id, single.id], representative: first.id), "旧組")
        let old = try await db.materialGroups()[0]
        model.remember(try await db.editMaterialGroup(old, dissolve: true)!, "旧組を解除")
        await model.reload()
        precondition(model.undoStack.count == 6)
        let session = MaterialGroupSession(create: model.items.filter { $0.id != single.id })
        model.materialGroupSession = session
        session.name = "春"
        await model.saveMaterialGroup(session)
        let plan = session.folderPlan!
        await model.confirmGroupFolder(session, plan: plan)
        precondition(model.undoStack.map(\.label) == ["残す"])
        let group = model.materialProjection!.groups[0]
        let rep = group.members.first { $0.id != group.record.representative }!
        model.remember(try await db.editMaterialGroup(group.record, representative: rep.id)!, "代表変更")
        await model.reload()
        model.selection.selectGroup([rep, single])
        precondition(model.chosen.count == 3 && model.undoStack.count == 2)
        try Data("new".utf8).write(to: plan.directory.appending(path: "added.png"))
        await model.reload()
        precondition(model.materialProjection!.groups[0].members.count == 3)
        precondition(model.chosen.map(\.id) == [single.id] && model.undoStack.map(\.label) == ["残す"])
        await model.undoEdit()
        precondition(model.undoStack.isEmpty && model.items.first { $0.id == single.id }?.tags == "")
        print("PASS folder move and automatic additions keep independent undo and selection only")
    }

    static func groupCards() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "sozai-cards-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let originals = root.appending(path: "images")
        try fm.createDirectory(at: originals, withIntermediateDirectories: true)
        for file in ["a.png", "b.png", "c.png"] {
            try Data("sample".utf8).write(to: originals.appending(path: file))
        }
        let locations = StorageLocations(supportRoot: root.appending(path: "support"), cacheRoot: root.appending(path: "cache"))
        let db = try Catalog(locations: locations)
        var folders = LibraryFolders()
        try folders.addMaterials([originals])
        try await db.save(folders)
        let model = LibraryModel(locations: locations)
        defer { model.stopObserving() }
        await model.open()
        let members = Array(model.items.prefix(2)), single = model.items[2]
        let session = MaterialGroupSession(create: members)
        model.materialGroupSession = session
        session.name = "山の四季"
        await model.saveMaterialGroup(session)
        let plan = session.folderPlan!
        precondition(!fm.fileExists(atPath: plan.directory.path))
        precondition(NSHostingView(rootView: MaterialGroupEditor(model: model, session: session)).fittingSize.width >= 460)
        await model.confirmGroupFolder(session, plan: plan)
        precondition(model.materialGroupSession == nil && model.visible.count == 2)
        let group = model.materialProjection!.groups[0]
        precondition(group.members.allSatisfy { $0.file.deletingLastPathComponent() == plan.directory })
        let representative = group.representative!
        func card(_ item: Asset, grid: Bool, active: Bool = false) -> AssetCard {
            let drag = DragSource(identity: .init(library: .materials, asset: item.id, original: item.file,
                compact: false, multiple: false), files: { [item.file] }, failure: {})
            return AssetCard(item: item, active: active, grid: grid, compact: false, model: model,
                colors: Palette(scheme: .light), drag: drag, activate: { preconditionFailure("unexpected selection") },
                select: { preconditionFailure("unexpected preview") })
        }
        for grid in [false, true] {
            let width: CGFloat = grid ? 140 : 326
            let row = card(representative, grid: grid)
            let host = NSHostingView(rootView: row.buttonStyle(.plain).frame(width: width))
            let normal = NSHostingView(rootView: card(single, grid: grid).buttonStyle(.plain).frame(width: width))
            precondition(row.title == "山の四季" && row.title != representative.rowTitle)
            precondition(host.fittingSize.height == normal.fittingSize.height)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.alphaValue = 0
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            host.layoutSubtreeIfNeeded()
            precondition(host.hitTest(NSPoint(x: 20, y: 20)) is FileDragView)
            let point = NSPoint(x: width - 22, y: grid ? 39 : host.bounds.midY)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 0, clickCount: 1, pressure: 1)!)
                await Task.yield()
            }
            precondition(model.visible.count == 3 && model.materialProjection!.expanded.contains(group.record.id))
            precondition(row.title == (grid ? representative.displayName : representative.rowTitle))
            precondition(host.fittingSize.height == normal.fittingSize.height)
            model.toggleMaterialGroup(group)
            precondition(model.visible.count == 2)
        }
        print("PASS named group folder confirmation, regular card height, titles, row and grid disclosure clicks, drag regions")
        model.stopObserving()
        let sounds = originals.appending(path: "音声グループ")
        try fm.createDirectory(at: sounds, withIntermediateDirectories: true)
        for file in [sounds.appending(path: "a"), sounds.appending(path: "b"), originals.appending(path: "single")] {
            let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
            let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16000)!
            silence.frameLength = 16000
            silence.floatChannelData![0].update(repeating: 0, count: 16000)
            let audio = try AVAudioFile(forWriting: file.appendingPathExtension("wav"), settings: format.settings)
            try audio.write(from: silence)
            try Data("音声".utf8).write(to: file.appendingPathExtension("txt"))
            try Data("0 1 a".utf8).write(to: file.appendingPathExtension("lab"))
        }
        let clips = try await db.scan(.materials).items.filter { $0.file.pathExtension == "wav" }
        for clip in clips { _ = try await db.toggleFavorite(id: clip.id) }
        await model.reload()
        let voice = model.materialProjection!.groups.first { $0.title == "音声グループ" }!.representative!
        let ordinary = model.items.first { $0.file.lastPathComponent == "single.wav" }!
        precondition(voice.favorite && voice.companions.compactMap(\.file).count == 2)
        let sound = card(voice, grid: false, active: true)
        let audioHost = NSHostingView(rootView: sound.buttonStyle(.plain).frame(width: 238))
        let compare = NSHostingView(rootView: card(ordinary, grid: false, active: true).buttonStyle(.plain).frame(width: 238))
        _ = try await WaveformReader.shared.load(voice.file)
        _ = try await WaveformReader.shared.load(ordinary.file)
        let windows = [audioHost, compare].map { host in
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: host.fittingSize),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = host
            window.alphaValue = 0
            window.orderFrontRegardless()
            return window
        }
        defer { windows.forEach { $0.orderOut(nil) } }
        // 両方の波形を読み込み、同じ状態の行を比較する。
        for _ in 0..<100 {
            for host in [audioHost, compare] { host.layoutSubtreeIfNeeded() }
            if [audioHost, compare].allSatisfy({ $0.fittingSize.height >= 78 }) { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        precondition(sound.title == "音声グループ")
        precondition(audioHost.fittingSize.height == compare.fittingSize.height, "\(audioHost.fittingSize) / \(compare.fittingSize)")
        let drag = audioHost.hitTest(NSPoint(x: 84, y: audioHost.bounds.midY)) as? FileDragView
        precondition(drag != nil && drag!.bounds.width >= 72)
        precondition(!(audioHost.hitTest(NSPoint(x: 216, y: audioHost.bounds.midY)) is FileDragView))
        print("PASS narrow selected audio group with favorite, waveform, TXT and LAB")
    }

    static func quickImageEditing() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "sozai-quick-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let originals = root.appending(path: "images")
        try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
        for name in ["a.png", "b.png", "c.png", "d.png"] {
            try Data("sample".utf8).write(to: originals.appending(path: name))
        }
        let locations = StorageLocations(supportRoot: root.appending(path: "support"), cacheRoot: root.appending(path: "cache"))
        let db = try Catalog(locations: locations)
        var folders = LibraryFolders()
        try folders.addMaterials([originals])
        try await db.save(folders)
        let ids = try await db.scan(.materials).items.map(\.id).sorted()
        try await db.edit([ids[0]], changes: [.tags: "海, 朝"])
        try await db.edit([ids[1], ids[2]], changes: [.tags: "海"])
        try await db.edit([ids[3]], changes: [.tags: "旅"])
        let model = LibraryModel(locations: locations)
        defer { model.stopObserving() }
        await model.open()
        model.query.type = .image
        model.toggleMultipleSelection()
        let images = model.visible.filter { $0.id != ids[3] }
        model.selection.selectGroup(images)
        let shown = model.quickGroupImages
        precondition(shown.count == 3)
        model.selection.selectGroup(Array(images.prefix(2)))
        let stale = await model.groupImages(shown, representative: ids[1])
        precondition(!stale && model.undoStack.isEmpty)
        model.selection.selectGroup(images)
        let created = await model.groupImages(model.quickGroupImages, representative: ids[1])
        precondition(created && model.chosenRows.map(\.id) == [ids[1]] && model.quickGroupImages.isEmpty)
        precondition(model.operationTargets(dragging: true).map(\.id) == [ids[1]])
        // サムネイルのボタンだけがクリックを受け、残りは従来通りドラッグできる。
        let drag = DragSource(identity: .init(library: .materials, asset: ids[1], original: images[1].file,
            compact: false, multiple: true), files: { [] }, failure: {})
        let host = NSHostingView(rootView: Color.gray.frame(width: 160, height: 190).overlay { drag }
            .modifier(GroupImageAction(compact: false, group: {})))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 190),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        precondition(host.hitTest(NSPoint(x: 19, y: 40)) === host)
        precondition(host.hitTest(NSPoint(x: 19, y: 150)) is FileDragView)
        let target = model.quickTagTarget!
        precondition(target.assets.count == 3 && target.common == ["海"] && model.materialGroupSession == nil)
        let history = try await db.recentTags(for: target.assets)
        precondition(target.suggestions(history).first == "旅" && !target.suggestions(history).contains("海"))
        let view = NSHostingView(rootView: QuickTags(target: target, model: model, colors: Palette(scheme: .light)))
        view.frame = NSRect(x: 0, y: 0, width: 210, height: 220)
        view.layoutSubtreeIfNeeded()
        precondition(view.fittingSize.width <= 210)
        let added = await model.addQuickTags(["旅"], to: target)
        precondition(added && model.quickTagTarget?.common == ["海", "旅"] && model.tags == nil)
        precondition(!model.hasTagsToRepeat)
        precondition(model.undoStack.count == 2 && model.chosen.first { $0.id == ids[0] }?.tagList == ["海", "朝", "旅"])
        let beforeSearch = model.quickTagTarget!
        model.query.expression = "tag:=朝"
        let rejected = await model.addQuickTags(["対象外"], to: beforeSearch)
        precondition(!rejected && model.quickTagTarget?.assets.map(\.id) == [ids[0]])
        let selected = await model.addQuickTags(TagText.input("海  空  光")!, to: model.quickTagTarget!)
        precondition(selected && model.chosen.first?.tagList == ["海", "朝", "旅", "空", "光"])
        precondition(model.items.filter { $0.id != ids[0] }.allSatisfy { !$0.tagList.contains("空") })
        await model.undoEdit()
        model.query.expression = ""
        await model.undoEdit()
        precondition(model.quickTagTarget?.common == ["海"] && model.undoStack.count == 1)
        await model.undoEdit()
        precondition(model.visible.count == 4 && model.undoStack.isEmpty && model.chosen.isEmpty)
        // サイズ情報の再取得中は空一覧になる。完了時に同じ組だけを自動選択する。
        for changeQuery in [false, true] {
            model.query.expression = "type:image size:>1B"
            await model.readSearchFiles(dimensions: false)
            model.selection.selectGroup(model.visible.filter { $0.id != ids[3] })
            let accepted = await model.groupImages(model.quickGroupImages, representative: ids[1])
            precondition(accepted && model.searchProgress != nil && model.chosen.isEmpty)
            if changeQuery { model.query.expression = "size:>2B" }
            await model.readSearchFiles(dimensions: false)
            precondition(model.searchProgress == nil && model.visible.count == 2)
            if changeQuery {
                precondition(model.chosen.isEmpty)
            } else {
                precondition(model.chosenRows.map(\.id) == [ids[1]] && model.quickTagTarget?.assets.count == 3)
            }
            model.query.expression = ""
            await model.undoEdit()
            precondition(model.visible.count == 4 && model.chosen.isEmpty)
        }
        model.selection.selectGroup(model.visible)
        let beforeExternal = model.quickTagTarget!
        _ = try await db.createMaterialGroup(members: [ids[0], ids[1]], representative: ids[1])
        let changed = await model.addQuickTags(["古い選択"], to: beforeExternal)
        let final = try await db.scan(.materials).items
        precondition(!changed && final.allSatisfy { !$0.tagList.contains("古い選択") })
        print("PASS quick grouping, drag scope, common and recent tags, filtered targets, stale selections and membership, separate Undo")
    }

    static func missingMaterials() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "sozai-missing-" + UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let originals = root.appending(path: "samples")
        try fm.createDirectory(at: originals, withIntermediateDirectories: true)
        let files = ["one.wav", "two.wav"].map { originals.appending(path: $0) }
        for file in files { try Data("sample".utf8).write(to: file) }
        let locations = StorageLocations(supportRoot: root.appending(path: "support"), cacheRoot: root.appending(path: "cache"))
        let db = try Catalog(locations: locations)
        var folders = LibraryFolders()
        try folders.addMaterials([originals])
        try await db.save(folders)
        let model = LibraryModel(locations: locations)
        defer { model.stopObserving() }
        await model.open()
        precondition(model.items.count == 2)
        model.setup = true
        for file in files { try fm.removeItem(at: file) }
        let session = MissingMaterialSession()
        session.open = true
        await session.refresh(model)
        precondition(session.items.count == 2 && session.selected.isEmpty)
        session.selected = Set(session.items.map(\.id))
        try Data("returned".utf8).write(to: files[0])
        await session.confirm(model)
        let untouched = try await db.assets(in: .materials)
        precondition(untouched.count == 2 && session.error != nil && session.selected.isEmpty)
        await session.refresh(model)
        precondition(session.items.count == 1 && session.error == nil)
        session.selected = [session.items[0].id]
        await session.confirm(model)
        let registered = try await db.assets(in: .materials)
        precondition(registered.map(\.file.lastPathComponent) == ["one.wav"] && model.items.map(\.file.lastPathComponent) == ["one.wav"])
        precondition(session.message != nil && session.items.isEmpty && !model.busy)
        let view = NSHostingView(rootView: MissingMaterialSheet(model: model, session: session))
        precondition(view.fittingSize.width >= 600)
        print("PASS missing materials review, changed selection blocked, confirmed cleanup and list refresh")
    }

    static func intakeAcrossLibraries() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let locations = StorageLocations(supportRoot: root.appending(path: "support"), cacheRoot: root.appending(path: "cache"))
        let db = try Catalog(locations: locations)
        var folders = LibraryFolders()
        let intakeRoot = ProcessInfo.processInfo.environment["SOZAI_INTAKE_TEST_ROOT"]
            .map { URL(fileURLWithPath: $0, isDirectory: true).appending(path: UUID().uuidString) }
        defer { if let intakeRoot { try? FileManager.default.removeItem(at: intakeRoot) } }
        for library in Library.allCases {
            let dir = (library == .materials ? intakeRoot ?? root : root).appending(path: library.rawValue)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try folders.choose(dir, for: library)
        }
        try await db.save(folders)
        let rule = FilenameTagRule(pattern: "icon", tags: ["アイコン"])
        _ = try await db.saveFilenameTagRules([rule], replacing: .empty)
        let model = LibraryModel(locations: locations)
        defer { model.stopObserving() }
        await model.open()
        for (index, library) in Library.allCases.enumerated() {
            await model.switchTo(library)
            let source = root.appending(path: "icon-\(index).svg")
            try Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10'/>".utf8).write(to: source)
            let folder = root.appending(path: "set-\(index)", directoryHint: .isDirectory)
            let nested = folder.appending(path: "nested/icon-in-set-\(index).svg")
            try FileManager.default.createDirectory(at: nested.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: nested)
            model.receive([source, folder])
            for _ in 0..<500 where model.busy { try await Task.sleep(for: .milliseconds(10)) }
            precondition(!model.busy && model.library == library && model.errorMessage == nil)
            let added = model.results[.materials]?.items.first { $0.file.lastPathComponent == source.lastPathComponent }
            precondition(added?.tagList == ["アイコン"] && added?.library == .materials)
            let inSet = model.results[.materials]?.items.first { $0.file.lastPathComponent == nested.lastPathComponent }
            precondition(inSet?.tagList == ["アイコン"] && inSet?.library == .materials)
            precondition(FileManager.default.fileExists(atPath: source.path))
            precondition(FileManager.default.fileExists(atPath: nested.path))
        }
        print("PASS single and folder intake with automatic tags across all three libraries")
    }

    static func main() async throws {
        _ = NSApplication.shared
        try await intakeAcrossLibraries()
        try await missingMaterials()
        try await quickImageEditing()
        try await groupCards()
        try await groupUndo()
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
        // 同じ実モデルで写真フォルダを追加し、撮影タブの静止画操作を確認。
        let photos = originals.appending(path:"photos"), movies = root.appending(path:"movies")
        try FileManager.default.createDirectory(at:photos,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:movies,withIntermediateDirectories:true)
        let photoURL = photos.appending(path:"shot.png"), movieURL = movies.appending(path:"take.mp4")
        let context = CGContext(data:nil,width:128,height:64,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red:0.4,green:0.2,blue:0.1,alpha:1)
        context.fill(CGRect(x:0,y:0,width:128,height:64))
        let writer = CGImageDestinationCreateWithURL(photoURL as CFURL,"public.png" as CFString,1,nil)!
        CGImageDestinationAddImage(writer,context.makeImage()!,nil)
        precondition(CGImageDestinationFinalize(writer))
        try Data("synthetic video".utf8).write(to:movieURL)
        let beforePhoto = try await db.scan(.materials).items.first { $0.file.lastPathComponent == "shot.png" }!
        try folders.chooseRoot(photos,for:.photos)
        try folders.choose(movies,for:.footage)
        model.draft = folders
        await model.apply()
        await model.switchTo(.footage)
        precondition(model.library == .footage && model.items.count == 2 && model.results[.footage]?.rootStates == [.footage:.ready,.photos:.ready])
        model.query.type = .image
        let photo = model.visible.first!
        precondition(photo.id == beforePhoto.id)
        precondition(model.visible.count == 1 && MediaType(photo.file) == .image && photo.take?.duration == nil && photo.companions.isEmpty)
        model.activateRow(photo.id,compact:true)
        model.togglePlayback()
        precondition(model.preview.file == nil && model.selected?.id == photo.id)
        model.enlargeSelection()
        precondition(model.enlarged?.id == photo.id)
        model.enlarged = nil
        let thumbnail = try await ImageReader().load(photo.file,size:.thumbnail,requireCanonical:true)
        precondition(thumbnail.width == 128 && thumbnail.height == 64)
        await model.toggleRejected()
        precondition(model.selected?.take?.rejected == false)
        await model.toggleFavorite()
        precondition(model.selected?.favorite == true)
        model.query.type = .video
        precondition(model.visible.count == 1 && MediaType(model.visible[0].file) == .video)
        model.query = LibraryQuery()
        model.selection.setMultiple(true,in:model.visible)
        model.selection.selectGroup(model.visible)
        let files = TransferPlan(targets:model.operationTargets(dragging:true),original:model.original).bodies
        precondition(Set(files.map(\.lastPathComponent)) == ["shot.png","take.mp4"])
        precondition(OriginalFiles.writers(for:files).count == 2)
        let offline = root.appending(path:"offline-photos")
        try FileManager.default.moveItem(at:photos,to:offline)
        await model.reload()
        precondition(model.results[.footage]?.rootStates == [.footage:.ready,.photos:.unavailable])
        model.selection.setMultiple(false,in:model.visible)
        model.query.type = .image
        let cached = model.visible.first!
        precondition(cached.id == photo.id && model.originalUnavailable(cached) && !model.canReadOriginal(cached))
        model.activateRow(cached.id,compact:true)
        model.enlargeSelection()
        precondition(model.enlarged == nil && model.preview.file == nil)
        precondition(model.fileOpeningPlan([cached.file],library:.footage).unavailable == [cached.file])
        try FileManager.default.moveItem(at:offline,to:photos)
        await model.reload()
        precondition(model.visible.first?.id == photo.id && model.visible.first?.favorite == true && model.canReadOriginal(model.visible.first!))
        await model.switchTo(.materials)
        await model.followUsage(beforePhoto.id)
        precondition(model.library == .footage && model.selected?.id == beforePhoto.id && model.canGoBack)
        await model.goBack()
        precondition(model.library == .materials)
        print("PASS actual LibraryModel shooting photo root settings, filter, static thumbnail and enlarged preview, no video playback/NG, mixed originals, offline opening refusal and same-ID reconnect/history navigation")
        // 実モデルの設定起動・明示プレビュー適用と撮影側からの共通Undo。
        await model.switchTo(.footage)
        model.openFilenameTags()
        precondition(model.autoTagsOpen && model.preview.file == nil)
        let session = FilenameTagSession()
        await session.load(model)
        precondition(session.saved == .empty && session.drafts.count == 1 && session.selectedID == session.drafts[0].id)
        let imported = FilenameTagSession()
        await imported.load(model)
        try imported.importRules(FilenameTagImport.example)
        precondition(imported.changed && imported.drafts.count == 1 && imported.selectedIndex == 0)
        imported.sample = "音声_Sweet_01.wav"
        await imported.validate(imported.validationInput, model: model)
        precondition(imported.sampleResult == "一致: 音声 Sweet")
        imported.drafts[0].rule.pattern = #"^(Sweet_)?sample\.wav$"#
        imported.drafts[0].text = "$1"
        imported.sample = "sample.wav"
        await imported.validate(imported.validationInput, model: model)
        precondition(imported.sampleResult == "条件に一致しましたが、追加できるタグがありません。")
        imported.sample = "other.wav"
        await imported.validate(imported.validationInput, model: model)
        precondition(imported.sampleResult == "一致しません")
        imported.drafts[0].text = "未保存 $1"
        let before = imported.drafts
        let bad = #"{"pattern":"(x)","tags":["$2"]}"#
        do {
            try imported.importRules("[\(FilenameTagImport.example),\(bad)]")
            preconditionFailure("invalid reference accepted")
        } catch FilenameTagImport.Failure.rule(2, _) {}
        precondition(imported.drafts == before && imported.selectedIndex == 0)
        try imported.importRules("[\(FilenameTagImport.example),\(FilenameTagImport.example)]")
        precondition(imported.drafts.count == 3 && imported.drafts[0] == before[0] && imported.selectedIndex == 1)
        let unchanged = try await db.filenameTagRules()
        precondition(unchanged == .empty)
        let rule = FilenameTagRule(pattern: "^(shot|take)\\.", regex: true, tags: ["BGM","new tag"])
        session.drafts[0] = FilenameTagSession.Draft(rule)
        session.selectedID = rule.id
        session.add()
        let malformed = session.selectedID!
        session.drafts[1].rule.regex = true
        session.drafts[1].rule.pattern = "("
        session.drafts[1].text = "invalid"
        session.selectedID = rule.id
        await session.save(model)
        precondition(session.error != nil && session.selectedID == malformed && session.invalid[malformed] != nil)
        precondition(session.saved == .empty && session.drafts[0].rule == rule)
        session.removeSelected()
        precondition(session.selectedID == rule.id && session.drafts.count == 1)
        session.sample = "SHOT.png"
        await session.validate(session.validationInput,model:model)
        precondition(session.sampleResult == "一致: BGM \"new tag\"")
        await session.makePreview(model)
        precondition(session.plan == nil && session.error != nil)
        await session.save(model)
        precondition(session.error == nil && session.saved?.rules == [rule])
        await session.makePreview(model)
        let cancelled = session.plan!
        precondition(cancelled.entries.count == 2 && model.items.allSatisfy { $0.tags.isEmpty })
        session.cancelPreview()
        await session.apply(cancelled, model: model)
        precondition(session.error != nil && model.autoTagsOpen && model.items.allSatisfy { $0.tags.isEmpty })
        await session.makePreview(model)
        await session.apply(session.plan!,model: model)
        precondition(session.error == nil && !model.autoTagsOpen)
        precondition(model.canUndoEdit && model.items.allSatisfy { $0.tagList == ["BGM","new tag"] })
        precondition(KeyAction.undoEdit.materialDetail(in:.footage,count:0) == .undoEdit)
        await model.undoEdit()
        precondition(!model.canUndoEdit && model.items.allSatisfy { $0.tags.isEmpty })
        let new = photos.appending(path:"shot.jpg")
        try FileManager.default.copyItem(at:photoURL,to:new)
        await model.reload()
        precondition(model.items.first { $0.file.lastPathComponent == "shot.jpg" }?.tagList == ["BGM","new tag"])
        print("PASS actual native model settings route, rule sample, explicit photo/video preview/apply, shooting Undo, new-file-only registration")
        // 設定は作品画面からも開ける。作品タグは対象外だが自動タグ受領証の通知・Undoは同じタブで使える。
        await model.switchTo(.works)
        model.openFilenameTags()
        let worksSession = FilenameTagSession()
        await worksSession.load(model)
        await worksSession.makePreview(model)
        let worksPlan = worksSession.plan!
        precondition(worksPlan.entries.count == 2 && worksPlan.entries.allSatisfy { $0.library == .footage })
        await worksSession.apply(worksPlan,model:model)
        precondition(worksSession.error == nil && !model.autoTagsOpen && model.library == .works)
        precondition(model.canUndoEdit && model.canUndoFilenameTags && model.showsFilenameTagFeedback && model.visibleEditMessage == "2 件に自動タグを追加")
        precondition(KeyAction.undoEdit.materialDetail(in:.works,count:0) == .undoEdit)
        await model.undoEdit()
        precondition(model.library == .works && !model.canUndoEdit && model.showsFilenameTagFeedback && model.visibleEditMessage?.hasPrefix("取り消しました") == true)
        let afterWorksUndo = try await model.catalog!.assets(in:.footage)
        precondition(afterWorksUndo.filter { $0.file.lastPathComponent != "shot.jpg" }.allSatisfy { $0.tags.isEmpty })
        precondition(afterWorksUndo.first { $0.file.lastPathComponent == "shot.jpg" }?.tagList == ["BGM","new tag"])
        // 素材の通常編集受領証は作品画面から取り消す対象に広げない。
        let material = try await model.catalog!.assets(in:.materials).first!
        var ordinary = TagEdit(); ordinary.addTags(["ordinary"])
        let ordinaryReceipt = try await model.catalog!.applyTags(ordinary,to:[material])!
        model.remember(ordinaryReceipt,"普通の素材編集")
        precondition(!model.canUndoEdit && !model.showsFilenameTagFeedback && model.visibleEditMessage == nil)
        await model.undoEdit()
        precondition(model.undoStack.last?.receipt.isFilenameTagEdit == false)
        await model.switchTo(.materials)
        precondition(model.canUndoEdit)
        await model.undoEdit()
        precondition(!model.canUndoEdit)
        print("PASS global filename-tag operation entered from Works retains completion and Undo on Works, ordinary material Undo remains restricted")



    }
}
