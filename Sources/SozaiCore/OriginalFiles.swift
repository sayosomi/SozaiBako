import AppKit

public enum OriginalFiles {
    public static func readable(_ file: URL) -> Bool {
        guard file.isFileURL, FileManager.default.isReadableFile(atPath: file.path),
              let values = try? URL(fileURLWithPath: file.path)
                .resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return false }
        return true
    }

    /// Resolve で確認済みの形式。1件でも欠けていれば部分的な受け渡しをしない。
    @MainActor
    public static func writers(for files: [URL]) -> [NSPasteboardItem] {
        var result: [NSPasteboardItem] = []
        for file in files {
            guard readable(file) else { return [] }
            let item = NSPasteboardItem()
            guard item.setString(file.absoluteString, forType: .fileURL),
                  item.setString(file.absoluteString, forType: .URL) else { return [] }
            result.append(item)
        }
        return result
    }
}
