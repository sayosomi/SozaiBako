import Foundation

enum TimelineError: Error { case invalidArchive, missingSequence, tooLarge, invalidSequence }

/// macOS 同梱の unzip でタイムラインと Media Pool の XML だけを読み取る。元ファイルと展開先には書き込まない。
enum TimelineArchive {
    static func sequence(_ file: URL) throws -> Data {
        try contents(file, includePool: false).sequence
    }

    static func contents(_ file: URL, includePool: Bool = true) throws -> (sequence: Data, pool: [Data]) {
        let names = try read(["-Z1", file.path], limit: 1024 * 1024)
        let paths = String(decoding: names, as: UTF8.self).split(separator: "\n")
        let entries = paths.filter { name in
            name.hasPrefix("SeqContainer/") && name.hasSuffix(".xml") && !name.dropFirst(13).contains("/")
        }
        guard entries.count == 1, let name = entries.first, !name.contains(where: { "*?[]\\\r".contains($0) })
        else { throw TimelineError.missingSequence }
        let content = try read(["-p", file.path, String(name)], limit: 32 * 1024 * 1024)
        guard !content.isEmpty else { throw TimelineError.invalidSequence }
        guard includePool else { return (content, []) }
        let folders = paths.filter { $0.hasPrefix("MediaPool/") && $0.hasSuffix("/MpFolder.xml") }
        guard !folders.isEmpty else { throw TimelineError.invalidArchive }
        guard folders.count <= 256 else { throw TimelineError.tooLarge }
        var remaining = 32 * 1024 * 1024
        var pool = [Data]()
        for folder in folders {
            try Task.checkCancellation()
            guard !folder.contains(where: { "*?[]\\\r".contains($0) }) else { throw TimelineError.invalidArchive }
            let data = try read(["-p", file.path, String(folder)], limit: remaining)
            remaining -= data.count
            pool.append(data)
        }
        return (content, pool)
    }

    private static func read(_ arguments: [String], limit: Int) throws -> Data {
        let pipe = Pipe(), job = Process()
        job.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        job.arguments = arguments
        job.environment = ["LC_ALL": "C"]
        job.standardOutput = pipe
        job.standardError = FileHandle.nullDevice
        job.standardInput = FileHandle.nullDevice
        try job.run()
        defer {
            try? pipe.fileHandleForReading.close()
            if job.isRunning { job.terminate() }
            job.waitUntilExit()
        }
        var output = Data()
        while let part = try pipe.fileHandleForReading.read(upToCount: 65536), !part.isEmpty {
            try Task.checkCancellation()
            guard output.count + part.count <= limit else { throw TimelineError.tooLarge }
            output.append(part)
        }
        job.waitUntilExit()
        guard job.terminationReason == .exit && job.terminationStatus == 0 else { throw TimelineError.invalidArchive }
        return output
    }
}
