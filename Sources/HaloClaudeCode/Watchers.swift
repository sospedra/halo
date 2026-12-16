import CoreServices
import Foundation

/// An FSEvents stream with file-level events. It calls `changed` with the paths, on `queue`.
final class FileEvents: @unchecked Sendable {
    private var stream: FSEventStreamRef?
    private let changed: @Sendable ([String]) -> Void

    init(roots: [URL], queue: DispatchQueue, changed: @escaping @Sendable ([String]) -> Void) {
        self.changed = changed
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil
        )
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<FileEvents>.fromOpaque(info).takeUnretainedValue()
            watcher.changed(unsafeBitCast(paths, to: NSArray.self) as? [String] ?? [])
        }
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
        stream = FSEventStreamCreate(
            nil, callback, &context, roots.map(\.path) as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.005, FSEventStreamCreateFlags(flags)
        )
        guard let stream else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }
}

/// A kqueue vnode source on one file or folder. It calls `changed` with the event mask, on `queue`.
/// C4 reads a transcript on write and extend. Delete and rename end the source. Link is a folder's new entry.
final class VnodeWatch: @unchecked Sendable {
    static var events: DispatchSource.FileSystemEvent { [.write, .extend, .delete, .rename, .link] }

    private let source: DispatchSourceFileSystemObject

    init?(_ url: URL, queue: DispatchQueue, changed: @escaping @Sendable (DispatchSource.FileSystemEvent) -> Void) {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: Self.events, queue: queue)
        source.setEventHandler { changed(source.data) }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        self.source = source
    }

    func stop() {
        source.cancel()
    }
}

/// Watches a folder's entries. While the folder does not exist, it watches the nearest folder above it,
/// and moves down when the folder appears. FSEvents cannot do this for a path that does not exist yet.
final class FolderWatch: @unchecked Sendable {
    private let target: URL
    private let queue: DispatchQueue
    private let changed: @Sendable () -> Void
    private var watch: VnodeWatch?
    private var watching: URL?

    init(_ target: URL, queue: DispatchQueue, changed: @escaping @Sendable () -> Void) {
        self.target = target
        self.queue = queue
        self.changed = changed
    }

    /// Call on `queue`.
    func start() {
        let folder = Self.nearestExisting(target)
        guard folder != watching else { return }
        watch?.stop()
        watching = folder
        watch = VnodeWatch(folder, queue: queue) { [weak self] _ in
            self?.moved()
        }
    }

    private func moved() {
        start()
        changed()
    }

    func stop() {
        watch?.stop()
        watch = nil
        watching = nil
    }

    static func nearestExisting(_ url: URL) -> URL {
        var folder = url
        while !FileManager.default.fileExists(atPath: folder.path), folder.pathComponents.count > 1 {
            folder = folder.deletingLastPathComponent()
        }
        return folder
    }
}

/// A kqueue process source that reports a PID's exit once.
final class ExitWatch: @unchecked Sendable {
    private let source: DispatchSourceProcess

    init(_ pid: Int32, queue: DispatchQueue, exited: @escaping @Sendable () -> Void) {
        let source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        source.setEventHandler {
            source.cancel()
            exited()
        }
        source.resume()
        self.source = source
    }

    func stop() {
        source.cancel()
    }

    static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
