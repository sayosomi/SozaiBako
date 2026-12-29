import Foundation
import SozaiCore

private func peak() -> Double {
    var stats = rusage()
    precondition(getrusage(RUSAGE_SELF, &stats) == 0)
    return Double(stats.ru_maxrss) / 1_048_576
}

private func timed<T: Sendable>(_ label: String, _ action: () async throws -> T) async rethrows -> T {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try await action()
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    print(label, String(format: "%.2f ms, peak %.1f MiB", ms, peak()))
    return value
}

private func previews(_ rows: ArraySlice<Asset>) async throws {
    for item in rows {
        switch MediaType(item.file) {
        case .image:
            let image = try await ImageReader.shared.load(item.file, size: .thumbnail)
            precondition(image.width == 420)
        case .audio:
            let audio = try await WaveformReader.shared.load(item.file)
            precondition(audio.peaks.count == 160)
        default: preconditionFailure("unexpected media")
        }
    }
}

@main struct LibraryRun {
    static func main() async throws {
        let args = CommandLine.arguments
        let root = URL(fileURLWithPath: args[1], isDirectory: true)
        let fm = FileManager.default
        let drive = root.appending(path: "test-ssd", directoryHint: .isDirectory)
        let takes = drive.appending(path: "takes", directoryHint: .isDirectory)
        let away = root.appending(path: "unplugged", directoryHint: .isDirectory)
        let area = StorageLocations(supportRoot: root.appending(path: UUID().uuidString), cacheRoot: root)
        if !fm.fileExists(atPath: drive.path) {
            try fm.createDirectory(at: takes, withIntermediateDirectories: true)
            for i in 0..<5_000 {
                for (name, ext) in [("花", "jpg"), ("風", "wav")] {
                    try fm.linkItem(at: root.appending(path: "sample." + ext),
                                    to: drive.appending(path: "\(name) \(i).\(ext)"))
                }
            }
            for i in 0..<2_000 {
                try fm.linkItem(at: root.appending(path: "sample.mov"), to: takes.appending(path: "\(i).mov"))
            }
        }
        var folders = LibraryFolders()
        try folders.choose(drive, for: .materials)
        try folders.choose(takes, for: .footage)
        let initial = try await timed("initial") {
            let db = try Catalog(locations: area)
            try await db.save(folders)
            return try await db.scan(.materials)
        }
        precondition(initial.items.count == 10_000)
        let (db, items) = try await timed("reopen") {
            let db = try Catalog(locations: area)
            return (db, try await db.scan(.materials).items)
        }
        precondition(items.map(\.id) == initial.items.map(\.id))
        let skipped = try await db.assets(in: .footage)
        precondition(skipped.isEmpty)
        var query = LibraryQuery()
        query.text = "風 ４９９９"
        let hits = await timed("search") { query.results(in: items) }
        precondition(hits.count == 1 && hits[0].file.lastPathComponent == "風 4999.wav")
        var book = SearchBook()
        let saved = try book.save(query, name: "検索", in: .materials)
        var counts = SidebarCounts(items)
        let first = await timed("saved") { counts.count(.saved(saved), book: book) }
        let total = await timed("saved × 100") {
            (0..<100).reduce(0) { value, _ in value + counts.count(.saved(saved), book: book) }
        }
        precondition(first == 1 && total == 100)
        let rows = items.sorted { $0.file.lastPathComponent < $1.file.lastPathComponent }
        let batch = (0..<5_000).flatMap { [rows[$0], rows[5_000 + $0]] }
        try await timed("first24") { try await previews(batch[0..<24]) }
        try await timed("repeat24") { try await previews(batch[0..<24]) }
        try await timed("scroll") {
            try await previews(batch[48..<52])
            try await previews(batch[9_960..<9_984])
        }
        try fm.moveItem(at: drive, to: away)
        let offline = try await timed("offline") { try await db.scan(.materials) }
        precondition(offline.state == .unavailable && offline.items.count == items.count)
        try fm.moveItem(at: away, to: drive)
        let back = try await timed("reconnect") { try await db.scan(.materials) }
        precondition(back.state == .ready && back.items.map(\.id) == items.map(\.id))
        let clips = try await timed("footage") { try await db.scan(.footage) }
        precondition(clips.items.count == 2_000 && clips.items.allSatisfy { $0.take?.duration != nil })
        try await timed("strip") {
            for sample in FilmSample.strip {
                _ = try await VideoReader.shared.load(clips.items[0].file, sample: sample)
            }
        }
        let rounds = Int(args[2])!
        try await timed("loop × \(rounds)") {
            for n in 0..<rounds {
                let offset = (n * 24) % 9_976
                try await previews(batch[offset..<(offset + 24)])
                query.text = "風 \(n % 5_000)"
                precondition(!query.results(in: items).isEmpty)
                if (n + 1).isMultiple(of: 100) { print("round", n + 1, "peak", peak()) }
            }
        }
        print("PASS  assets 10000, footage 2000, IDs stable")
    }
}
