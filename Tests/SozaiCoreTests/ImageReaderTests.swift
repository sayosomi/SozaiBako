import CoreGraphics
import Foundation
import ImageIO
import SozaiCore
import Testing

private func writeImage(_ file: URL, width: Int, height: Int) throws {
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                         bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0.1, green: 0.5, blue: 0.6, alpha: 1)
    context.fillEllipse(in: CGRect(x: 10, y: 10, width: height - 20, height: height - 20))
    let frame = try #require(context.makeImage())
    let writer = try #require(CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(writer, frame, nil)
    try #require(CGImageDestinationFinalize(writer))
}

@Test("透過と縦横比を維持し、拡大時は原本から読み込む")
func previewSize() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let file = try tmp.file("大きい画像.png")
    try writeImage(file, width: 3200, height: 1600)
    let db = try Catalog(locations: tmp.locations)
    let id = try await db.register(file, in: .materials)
    let info = try await SearchFileInfo.read([id: file], dimensions: true)
    var query = LibraryQuery()
    query.expression = "width:>=3200 height:1600"
    let rows = try await db.assets(in: .materials)
    #expect(query.results(in: rows, files: info).map(\.id) == [id])
    let reader = ImageReader()
    let thumb = try await reader.load(file, size: .thumbnail)
    #expect(thumb.width == 420 && thumb.height == 210)
    #expect(thumb.alphaInfo == .premultipliedLast || thumb.alphaInfo == .premultipliedFirst)
    let full = try await reader.load(file, size: .expanded)
    #expect(full.width == 3200 && full.height == 1600)
    try writeImage(file, width: 500, height: 1000)
    let changed = try await reader.load(file, size: .thumbnail)
    #expect(changed.width == 210 && changed.height == 420)
}

@Test("壊れた画像の後も次のサムネイルが取得できる")
func recoversFromUnreadableImage() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let broken = try tmp.file("broken.png")
    let valid = try tmp.file("good.png")
    try writeImage(valid, width: 128, height: 128)
    let reader = ImageReader()
    await #expect(throws: CocoaError.self) { try await reader.load(broken, size: .thumbnail) }
    let preview = try await reader.load(valid, size: .thumbnail)
    #expect(preview.width == 128)
}

@Test("PNG と SVG を空白を含む場所から追加し、画像として検索・自動タグ付け・プレビューできる")
func intakeImageFormats() async throws {
    let tmp = TestStorage()
    defer { try? tmp.remove() }
    let parent = ProcessInfo.processInfo.environment["SOZAI_INTAKE_TEST_ROOT"]
        .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? tmp.root
    let dest = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dest) }
    var folders = LibraryFolders()
    try folders.choose(dest, for: .materials)
    let catalog = try Catalog(locations: tmp.locations)
    try await catalog.save(folders)
    let rule = FilenameTagRule(enabled: true, pattern: "sample", regex: false, caseSensitive: false, tags: ["見本"])
    _ = try await catalog.saveFilenameTagRules([rule], replacing: .empty)
    let png = try tmp.file("sample folder/sample.png"), svg = try tmp.file("sample folder/sample.SVG")
    try writeImage(png, width: 160, height: 80)
    try Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 160 80'><rect width='80' height='80' fill='red'/></svg>".utf8).write(to: svg)
    for entry in try await catalog.prepareIntake([png, svg]) {
        #expect(try await catalog.accept(entry, includeCompanions: false) == .copied)
        #expect(try await catalog.accept(entry, includeCompanions: false) == .existing)
        #expect(try Data(contentsOf: entry.original) == Data(contentsOf: dest.appending(path: entry.original.lastPathComponent)))
    }
    var query = LibraryQuery()
    query.type = .image
    let images = query.results(in: try await catalog.scan(.materials).items)
    #expect(images.count == 2)
    for image in images {
        #expect(image.tagList == ["見本"])
        let thumb = try await ImageReader.shared.load(image.file, size: .thumbnail)
        #expect(thumb.width == thumb.height * 2)
        if image.file.pathExtension.lowercased() == "svg" {
            let bytes = try #require(thumb.dataProvider?.data)
            let pixels = try #require(CFDataGetBytePtr(bytes))
            let middleRow = thumb.bytesPerRow * (thumb.height / 2)
            #expect(pixels[middleRow + thumb.width + 3] == 255)
            #expect(pixels[middleRow + 3 * thumb.width + 3] == 0)
        }
    }
}
