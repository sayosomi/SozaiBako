import CoreServices
import Foundation
import SozaiCore

/// FSEvents の個別パスを見て、対象のライブラリだけを再走査する。
@MainActor
final class FolderWatch {
    private final class Handler {
        let folders: LibraryFolders
        let root: FolderRoot
        let changed: @MainActor () -> Void
        init(_ folders: LibraryFolders, root: FolderRoot, changed: @escaping @MainActor () -> Void) {
            self.folders = folders
            self.root = root
            self.changed = changed
        }
    }

    private var stream: FSEventStreamRef?

    func observe(_ folders: LibraryFolders, library: Library = .materials, changed: @escaping @MainActor () -> Void) -> Bool {
        observeRoot(folders, root: FolderRoot(library: library), changed: changed)
    }

    func observeRoot(_ folders: LibraryFolders, root: FolderRoot, changed: @escaping @MainActor () -> Void) -> Bool {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
        let paths = root == .materials ? folders.materialPaths : [folders.path(for: root)].compactMap { $0 }
        guard !paths.isEmpty else { return true }
        let handler = Handler(folders, root: root, changed: changed)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(handler).toOpaque(),
            retain: { ptr in
                guard let ptr else { return nil }
                _ = Unmanaged<Handler>.fromOpaque(ptr).retain()
                return ptr
            },
            release: { ptr in
                if let ptr { Unmanaged<Handler>.fromOpaque(ptr).release() }
            }, copyDescription: nil)
        let created = withExtendedLifetime(handler) {
            FSEventStreamCreate(nil, { _, info, count, paths, flags, _ in
                guard let info else { return }
                let handler = Unmanaged<Handler>.fromOpaque(info).takeUnretainedValue()
                let names = paths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
                for i in 0..<count {
                    let path = String(cString: names[i])
                    if flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 ||
                        handler.folders.ownerRoot(of: path) == handler.root {
                        MainActor.assumeIsolated { handler.changed() }
                        break
                    }
                }
            }, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.65, FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot))
        }
        guard let created else { return false }
        FSEventStreamSetDispatchQueue(created, DispatchQueue.main)
        guard FSEventStreamStart(created) else {
            FSEventStreamInvalidate(created)
            FSEventStreamRelease(created)
            return false
        }
        stream = created
        return true
    }
}
