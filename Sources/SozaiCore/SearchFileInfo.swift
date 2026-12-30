import AVFoundation
import ImageIO

/// サイズ・寸法を使う検索だけで読み取る。撮影映像は取得済みの TakeInfo を使う。
public struct SearchFileInfo: Sendable {
    let bytes: Int?
    let resolution: VideoResolution?

    public static func read(_ files: [Int64: URL], dimensions: Bool) async throws -> [Int64: Self] {
        var result = [Int64: Self]()
        for (id, file) in files {
            try Task.checkCancellation()
            guard file.isFileURL else { continue }
            let bytes = try? URL(fileURLWithPath: file.path).resourceValues(forKeys: [.fileSizeKey]).fileSize
            var resolution: VideoResolution?
            if dimensions {
                switch MediaType(file) {
                case .image: resolution = imageSize(file)
                case .video:
                    if let track = try? await AVURLAsset(url: file).loadTracks(withMediaType: .video).first {
                        resolution = try? await VideoResolution.read(track)
                    }
                default: break
                }
            }
            result[id] = Self(bytes: bytes, resolution: resolution)
        }
        return result
    }

    private static func imageSize(_ file: URL) -> VideoResolution? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, let height = info[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let rotated = (info[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return VideoResolution(width: rotated ? height : width, height: rotated ? width : height)
    }
}
