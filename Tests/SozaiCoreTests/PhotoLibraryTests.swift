import CoreGraphics
import Foundation
import ImageIO
@testable import SozaiCore
import Testing

private func syntheticPhoto(_ file: URL, capture: String? = "2026:12:30 21:30:00") throws {
    let context = try #require(CGContext(data:nil,width:120,height:80,bitsPerComponent:8,bytesPerRow:0,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red:0.3,green:0.2,blue:0.1,alpha:1)
    context.fill(CGRect(x:0,y:0,width:120,height:80))
    let image = try #require(context.makeImage())
    let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL,"public.jpeg" as CFString,1,nil))
    var properties: [CFString:Any] = [:]
    if let capture {
        properties[kCGImagePropertyExifDictionary] = [
            kCGImagePropertyExifDateTimeOriginal: capture,
            kCGImagePropertyExifOffsetTimeOriginal: "+09:00"
        ]
    }
    CGImageDestinationAddImage(writer,image,properties as CFDictionary)
    try #require(CGImageDestinationFinalize(writer))
}

private func photoMove(_ file: URL, to folder: URL) -> TrashMoveOutcome {
    let destination = folder.appending(path:UUID().uuidString + "-" + file.lastPathComponent)
    do { try FileManager.default.moveItem(at:file,to:destination); return TrashMoveOutcome(destination:destination,error:nil) }
    catch { return TrashMoveOutcome(destination:nil,error:error.localizedDescription) }
}

@Test("写真と映像の別フォルダ・入れ子所有・旧設定・ImageIO撮影日時・両方向の切断と再接続")
func photoRootsAndCapture() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let videoURL = try tmp.file("materials/shooting/clip.mp4")
    let photoURL = try tmp.file("materials/shooting/photos/clip.jpg")
    try syntheticPhoto(photoURL)
    _ = try tmp.file("materials/shooting/clipM01.XML")
    _ = try tmp.file("materials/shooting/photos/clip.xml")
    _ = try tmp.file("materials/shooting/photo-outside.jpg")
    _ = try tmp.file("materials/shooting/photos/video-outside.mov")
    _ = try tmp.file("materials/general.png")
    let materials = videoURL.deletingLastPathComponent().deletingLastPathComponent()
    let videoRoot = videoURL.deletingLastPathComponent(), photoRoot = photoURL.deletingLastPathComponent()
    var folders = LibraryFolders()
    try folders.choose(materials,for:.materials)
    try folders.choose(videoRoot,for:.footage)
    let oldJSON = try JSONEncoder().encode(folders)
    #expect(try JSONDecoder().decode(LibraryFolders.self,from:oldJSON).photoPath == nil)
    try folders.chooseRoot(photoRoot,for:.photos)
    #expect(try JSONDecoder().decode(LibraryFolders.self,from:JSONEncoder().encode(folders)) == folders)
    #expect(folders.ownerRoot(of:try actualPath(photoURL)) == .photos)
    #expect(folders.owner(of:try actualPath(photoURL)) == .footage)
    do {
        try folders.chooseRoot(videoRoot,for:.photos)
        Issue.record("duplicate folder accepted")
    } catch FolderError.duplicateDirectory {}
    #expect(folders.photoPath == (try actualPath(photoRoot)))
    let db = try Catalog(locations:tmp.locations)
    try await db.save(folders)
    let initial = try await db.scan(.footage)
    #expect(initial.rootStates == [.footage:.ready,.photos:.ready])
    #expect(Set(initial.items.map { $0.file.lastPathComponent }) == ["clip.mp4","clip.jpg"])
    let photo = try #require(initial.items.first { FolderRoot.of($0) == .photos })
    let video = try #require(initial.items.first { FolderRoot.of($0) == .footage })
    #expect(photo.take?.duration == nil && photo.companions.isEmpty && photo.take?.photoDateSource == .exif)
    #expect(photo.take?.recorded == ISO8601DateFormatter().date(from:"2026-12-30T12:30:00Z"))
    #expect(photo.take?.resolution == VideoResolution(width:120,height:80))
    #expect(video.companions.first?.file?.lastPathComponent == "clipM01.XML" && video.take?.photoDateSource == nil)
    let mixed = TransferPlan(targets:[video,photo],original:{ $0.file })
    #expect(mixed.files.map(\.lastPathComponent) == ["clip.mp4","clipM01.XML","clip.jpg"])
    #expect(mixed.verifiedFiles(targets:[video,photo],context:initial.transferContext,folders:folders,original:{ $0.file }) == mixed.files)
    #expect(try await db.scan(.materials).items.map { $0.file.lastPathComponent } == ["general.png"])
    #expect(TakeGroup.organize(initial.items).allSatisfy { group in group.items.allSatisfy { FolderRoot.of($0) == FolderRoot.of(group.items[0]) } })
    let summary = TakeSummary(initial.items)
    #expect(summary.photoCount == 1 && summary.videoCount == 1 && summary.label.contains("1 枚"))
    #expect(TakeSummary([photo]).label == "1 枚")
    var query = LibraryQuery(); query.type = .image
    #expect(query.results(in:initial.items).map(\.id) == [photo.id])
    query.type = .video
    #expect(query.results(in:initial.items).map(\.id) == [video.id])
    query.expression = "has:xml"
    #expect(query.results(in:initial.items).map(\.id) == [video.id])
    query.expression = "duration:>=0"
    #expect(!query.results(in:initial.items,durations:[photo.id:5]).contains { $0.id == photo.id })
    await #expect(throws:CatalogError.unknownRecord) { try await db.toggleRejected(id:photo.id) }
    try await db.edit([photo.id],changes:[.note:"写真の個別メモ"])
    try await db.toggleFavorite(id:photo.id)
    try await db.updateGroup([photo.id],label: { var label = TakeLabel(); label.name = "写真の組"; return label }())
    let disconnected = tmp.root.appending(path:"off-photos")
    try FileManager.default.moveItem(at:photoRoot,to:disconnected)
    _ = try tmp.file("materials/shooting/new.mov")
    let partial = try await db.scan(.footage)
    #expect(partial.state == .ready && partial.rootStates == [.footage:.ready,.photos:.unavailable])
    let cached = try #require(partial.items.first { $0.id == photo.id })
    #expect(!partial.isReady(cached) && cached.note == "写真の個別メモ" && cached.favorite && cached.take?.recorded == photo.take?.recorded)
    #expect(cached.take?.label.name == "写真の組" && partial.items.contains { $0.file.lastPathComponent == "new.mov" })
    let blocked = try await db.prepareTrash([.asset(.footage,photo.id)])
    #expect(!blocked.canExecute)
    // 同じパスに祖先リンクが出現しても写真を開かず、映像側の走査を妨げない。
    try FileManager.default.createSymbolicLink(at:photoRoot,withDestinationURL:disconnected)
    let linked = try await db.scan(.footage)
    #expect(linked.rootStates == [.footage:.ready,.photos:.unreadable])
    let stalePhoto = try #require(linked.items.first { $0.id == photo.id })
    let currentVideo = try #require(linked.items.first { $0.id == video.id })
    let blockedTransfer = TransferPlan(targets:[currentVideo,stalePhoto],original:{ $0.file })
    #expect(blockedTransfer.verifiedFiles(targets:[currentVideo,stalePhoto],context:linked.transferContext,folders:folders,original:{ $0.file }).isEmpty)
    #expect(!OriginalFiles.readableCanonical(stalePhoto.file))
    await #expect(throws:CocoaError.self) { try await ImageReader().load(stalePhoto.file,size:.thumbnail,requireCanonical:true) }
    try FileManager.default.removeItem(at:photoRoot)
    try FileManager.default.moveItem(at:disconnected,to:photoRoot)
    let recovered = try await Catalog(locations:tmp.locations).scan(.footage)
    #expect(recovered.isReady(cached) && recovered.items.first { $0.id == photo.id }?.note == cached.note)
    // 写真だけ接続した逆方向の独立走査。
    let independent = tmp.root.appending(path:"independent-photos")
    try FileManager.default.moveItem(at:photoRoot,to:independent)
    try folders.chooseRoot(independent,for:.photos)
    try await db.save(folders)
    let elsewhere = tmp.root.appending(path:"off-video")
    try FileManager.default.moveItem(at:videoRoot,to:elsewhere)
    let reverse = try await db.scan(.footage)
    #expect(reverse.state == .ready && reverse.rootStates == [.footage:.unavailable,.photos:.ready])
    #expect(reverse.items.contains { $0.file.lastPathComponent == "clip.jpg" } && reverse.items.contains { $0.id == video.id })
}

@Test("撮影写真だけでも管理でき、使用履歴とゴミ箱復元・バックアップを写真IDごと保つ")
func photoHistoryTrashBackup() async throws {
    let tmp = TestStorage(), restoredStorage = TestStorage()
    let domain = "test." + UUID().uuidString
    let settings = try #require(UserDefaults(suiteName:domain))
    defer { try? tmp.remove(); try? restoredStorage.remove(); settings.removePersistentDomain(forName:domain) }
    let file = try tmp.file("photos/picture.jpg")
    try syntheticPhoto(file,capture:nil)
    let ignored = try tmp.file("photos/not-video.mov")
    let workRoot = try tmp.file("works/seed.txt").deletingLastPathComponent()
    let output = workRoot.appending(path:"finished.mov")
    try await makeMovie(output,vertical:false,frames:6)
    var folders = LibraryFolders()
    try folders.chooseRoot(file.deletingLastPathComponent(),for:.photos)
    try folders.choose(workRoot,for:.works)
    let db = try Catalog(locations:tmp.locations); try await db.save(folders)
    let work = try await db.saveWork(video:output,info:WorkInfo(video:output))
    try archiveFixture(workRoot.appending(path:"finished.drt"),xml:sequenceFixture(trackFixture(clipFixture(try actualPath(file),0,3) + clipFixture(try actualPath(ignored),3,3))))
    _ = try await db.detectExports {}
    try await db.refreshUsage()
    let scan = try await db.scan(.footage)
    #expect(scan.rootStates == [.footage:.unconfigured,.photos:.ready] && scan.items.count == 1)
    let photo = try #require(scan.items.first)
    #expect(photo.file.lastPathComponent == "picture.jpg" && photo.take?.duration == nil)
    #expect(photo.take?.photoDateSource == .fileCreated || photo.take?.photoDateSource == .fileModified)
    #expect(photo.appearances.map(\.work) == [work])
    let history = try #require(try await db.versionList().first?.history)
    #expect(history.used.map(\.asset) == [photo.id])
    let ignoredPath = try actualPath(ignored)
    #expect(history.pending.count == 1 && history.pending.first?.asset == nil && history.pending.first?.path == ignoredPath)
    try await db.edit([photo.id],changes:[.note:"保持する写真メモ"])
    try await db.toggleFavorite(id:photo.id)
    let original = try Data(contentsOf:photo.file)
    let destination = try URL(fileURLWithPath:actualPath(tmp.file("trash-substitute/seed").deletingLastPathComponent()),isDirectory:true)
    let plan = try await db.prepareTrash([.asset(.footage,photo.id)])
    #expect(plan.canExecute && plan.files == [photo.file])
    let moved = try await db.executeTrashAndScan(plan,in:.footage,confirmed:true) { photoMove($0,to:destination) }
    #expect(moved.result.moved.count == 1 && moved.scan?.items.isEmpty == true)
    #expect(try await db.versionList().first?.history == history)
    let restore = try #require(try await db.prepareTrashRestore())
    let result = try await db.restoreTrashAndScan(restore,confirmed:true)
    let recovered = try #require(result.scans[.footage]?.items.first)
    #expect(result.result.outcome == .completed && recovered.id == photo.id && recovered.note == "保持する写真メモ" && recovered.favorite)
    #expect(recovered.appearances.map(\.work) == [work])
    #expect(try Data(contentsOf:photo.file) == original)
    let backup = tmp.root.appending(path:"backup",directoryHint:.isDirectory)
    try await db.backup(to:backup,preferences:PersonalSettings(settings))
    try FileManager.default.createDirectory(at:restoredStorage.locations.support.deletingLastPathComponent(),withIntermediateDirectories:true)
    try Catalog.restore(from:backup,into:restoredStorage.locations.support.deletingLastPathComponent())
    try Catalog.activateRestore(at:restoredStorage.locations,defaults:settings)
    let reopened = try Catalog(locations:restoredStorage.locations)
    #expect(try await reopened.folders() == folders)
    #expect(try await reopened.scan(.footage).items.first?.note == recovered.note)
    #expect(try await reopened.versionList().first?.history == history)
}

@Test("既存素材内の写真フォルダを登録し直しても同じ台帳ID・情報・過去履歴を保ち現在の撮影タブへ移動")
func reclassifiedPhotoHistory() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let photo = try tmp.file("materials/photos/picture.jpg")
    try syntheticPhoto(photo)
    let db = try Catalog(locations:tmp.locations)
    var folders = LibraryFolders()
    try folders.choose(photo.deletingLastPathComponent().deletingLastPathComponent(),for:.materials)
    try await db.save(folders)
    let original = try #require(try await db.scan(.materials).items.first)
    try await db.edit([original.id],changes:[.note:"元の素材メモ",.tags:"保持"])
    let output = try tmp.file("work.mov")
    let work = try await db.saveWork(video:output,info:WorkInfo(video:output))
    try await db.editUsage(work,action:.use(original.id))
    let history = try #require(try await db.versionList().first?.history)
    #expect(history.used.first?.library == .materials)
    try folders.chooseRoot(photo.deletingLastPathComponent(),for:.photos)
    try await db.save(folders)
    #expect(try await db.currentUsageLibrary(asset:original.id) == .footage)
    let new = try #require(try await db.scan(.footage).items.first)
    #expect(new.id == original.id && new.note == "元の素材メモ" && new.tagList == ["保持"])
    #expect(new.appearances.map(\.work) == [work])
    #expect(try await db.scan(.materials).items.isEmpty)
    #expect(try await db.versionList().first?.history == history)
}
