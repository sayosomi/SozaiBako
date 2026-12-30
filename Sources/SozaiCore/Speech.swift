import AppKit

/// 読み取った本文は走査結果だけに保持し、台帳やメモには保存しない。
public enum SpeechContent: Equatable, Sendable {
    case notLinked, empty, unavailable, unreadable, unknownEncoding
    case text(String)

    public var body: String? {
        if case .text(let value) = self { return value }
        return nil
    }

    public var excerpt: String? {
        guard let body else { return nil }
        let first = String(body.prefix { !$0.isNewline })
        return first.isEmpty ? nil : first
    }

    public var message: String? {
        switch self {
        case .notLinked, .text: nil
        case .empty: "TXT が空です"
        case .unavailable: "素材フォルダが未接続です"
        case .unreadable: "TXT を読み取れません"
        case .unknownEncoding: "TXT の文字コードを判定できません"
        }
    }

    static func decode(_ data: Data) -> Self {
        let bom: [UInt8] = [0xEF, 0xBB, 0xBF]
        let decoded: String?
        if data.starts(with: bom) {
            decoded = String(data: data.dropFirst(bom.count), encoding: .utf8)
        } else {
            decoded = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS)
        }
        // NUL やタブ・改行以外の C0/C1 制御文字を含むバイナリを本文にしない。
        guard let decoded, decoded.unicodeScalars.allSatisfy({
            let code = $0.value
            return code == 9 || code == 10 || code == 13 || (code >= 32 && !(127...159).contains(code))
        }) else { return .unknownEncoding }
        return decoded.isEmpty ? .empty : .text(decoded)
    }

    static func read(_ file: URL?, state: FolderState) -> Self {
        guard let file else { return .notLinked }
        switch state {
        case .unavailable, .unconfigured: return .unavailable
        case .unreadable: return .unreadable
        case .ready: break
        }
        do {
            let current = URL(fileURLWithPath: file.path, isDirectory: false)
            let values = try current.resourceValues(forKeys: [.canonicalPathKey, .isSymbolicLinkKey, .isRegularFileKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  (values.canonicalPath ?? current.standardizedFileURL.path) == file.path
            else { return .unreadable }
            let stamp = try ExportStamp(current)
            let data = try Data(contentsOf: current)
            guard try ExportStamp(current) == stamp else { return .unreadable }
            return decode(data)
        } catch { return .unreadable }
    }

    /// 本文を取得できなければ、既存のクリップボードに一切触らない。
    @MainActor
    @discardableResult
    public func copy(to pasteboard: NSPasteboard) -> Bool {
        guard let body, !body.isEmpty else { return false }
        let item = NSPasteboardItem()
        guard item.setString(body, forType: .string) else { return false }
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }
}

extension Catalog {
    func addingSpeech(_ items: [Asset], state: FolderState) throws -> [Asset] {
        try items.map { item in
            try Task.checkCancellation()
            var asset = item
            let txt = item.companions.first { $0.role == .txt }?.file
            let stamp = state == .ready && txt != nil ? try? ExportStamp(item.file) : nil
            asset.speech = SpeechContent.read(txt, state: state)
            if state == .ready, txt != nil {
                if let stamp, (try? ExportStamp(item.file)) == stamp { asset.speechBodyStamp = stamp }
                else { asset.speech = .unreadable }
            }
            return asset
        }
    }

    /// コピー直前に台帳の関連と現時点の本文を確認。表示した本文と一致しないときはコピーしない。
    public func verifiedSpeech(from shown: Asset) throws -> SpeechContent? {
        guard shown.library == .materials, shown.speech.body != nil,
              let stamp = shown.speechBodyStamp, (try? ExportStamp(shown.file)) == stamp,
              let expected = shown.companions.first(where: { $0.role == .txt })?.file,
              try currentCompanion(for: shown, role: .txt) == expected
        else { return nil }
        let content = SpeechContent.read(expected, state: .ready)
        guard content == shown.speech, (try? ExportStamp(shown.file)) == stamp else { return nil }
        return content
    }
}
