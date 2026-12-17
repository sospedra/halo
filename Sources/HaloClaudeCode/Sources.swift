import Foundation
import HaloKit

/// A session's own record, ~/.claude/sessions/<pid>.json. It names the session of a socket's PID.
struct SessionFile: Sendable, Decodable, Equatable {
    let sessionId: String
    let name: String?
    let cwd: String?
    let kind: String?

    static func read(_ folder: URL, pid: Int32) -> SessionFile? {
        let url = folder.appending(path: "\(pid).json")
        return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(SessionFile.self, from: $0) }
    }
}

/// A live session's inbox socket, `<folder>/<pid>.sock` (decision 9.6).
struct SocketSighting: Sendable {
    let pid: Int32
    let path: String
    let file: SessionFile?
}

struct SocketChange: Sendable {
    var appeared: [SocketSighting] = []
    var gone: [Int32] = []
    let at: Date
}

/// The live sockets of the socket folders: PID to socket path. A file whose process is gone does not count.
enum SocketScan {
    static func sockets(in folders: [URL]) -> [Int32: String] {
        let pairs = folders.flatMap { folder in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            return names.compactMap { name -> (Int32, String)? in
                guard name.hasSuffix(".sock"), let pid = PID.parse(name.dropLast(".sock".count)), ExitWatch.isAlive(pid) else { return nil }
                return (pid, folder.appending(path: name).path)
            }
        }
        return Dictionary(pairs, uniquingKeysWith: { first, _ in first })
    }
}

/// What the sources tell the loop besides inputs: settings.json changed, the roster file changed.
struct Signals: Sendable {
    let settings: @Sendable () -> Void
    let roster: @Sendable () -> Void
}

/// Every file and process source of the provider. All its state lives on `queue`.
final class Sources: @unchecked Sendable {
    static let activeLimit = 64

    let queue = DispatchQueue(label: "claude-code.sources")
    private let options: ClaudeCodeOptions
    private let feed: AsyncStream<Input>.Continuation
    private let offsets: OffsetBook
    private let settingsPath: String
    private let rosterPath: String
    private let signals: Signals
    private var roots: [URL]
    private var live = false
    private let cancelled = Locked(false)
    private var sockets: [Int32: String] = [:]
    private var active: [String: VnodeWatch] = [:]
    private var activeOrder: [String] = []
    private var exits: [Int32: ExitWatch] = [:]
    private var streams: [FileEvents] = []
    private var trees: Set<String> = []
    private var folders: [FolderWatch] = []

    init(options: ClaudeCodeOptions, feed: AsyncStream<Input>.Continuation, signals: Signals) {
        self.options = options
        self.feed = feed
        self.signals = signals
        offsets = OffsetBook(file: options.paths.offsetsFile)
        roots = options.paths.projectsFolders.map(Self.resolved)
        settingsPath = Self.resolved(options.paths.settingsFile).standardizedFileURL.path
        rosterPath = Self.resolved(options.paths.rosterFile).standardizedFileURL.path
    }

    // MARK: - Life

    /// Booting, catching up: the live sockets first, then every transcript of the window, newest first.
    func catchUp() async {
        await onQueue {
            self.scanSockets()
            for root in self.roots { self.index(root) }
        }
    }

    /// Watches every source, then reads the sockets and transcripts again from where the first scan left them,
    /// so a line written between the scan and the watch is read now, not at the next write of its file.
    func start() {
        queue.async {
            self.live = true
            self.watchFiles()
            for folder in self.options.paths.socketFolders { self.watchSockets(folder) }
            self.scanSockets()
            for root in self.roots { self.index(root) }
        }
    }

    func stop() async {
        await onQueue {
            self.streams.forEach { $0.stop() }
            self.folders.forEach { $0.stop() }
            self.active.values.forEach { $0.stop() }
            self.exits.values.forEach { $0.stop() }
            self.streams = []
            self.trees = []
            self.folders = []
            self.active = [:]
            self.exits = [:]
            self.offsets.flush()
        }
    }

    /// A path with symbolic links resolved, also for a file that does not exist yet. FSEvents reports
    /// `/private/var/...` where Foundation says `/var/...`, so paths compare in their standardized form.
    static func resolved(_ url: URL) -> URL {
        let existing = FolderWatch.nearestExisting(url)
        let rest = url.standardizedFileURL.pathComponents.dropFirst(existing.standardizedFileURL.pathComponents.count)
        return rest.reduce(existing.resolvingSymlinksInPath()) { $0.appending(path: $1) }
    }

    private func onQueue(_ work: @escaping @Sendable () -> Void) async {
        await withCheckedContinuation { continuation in
            queue.async {
                work()
                continuation.resume()
            }
        }
    }

    /// Stops the first scan before its next file, when the provider stops while it scans.
    func cancelScan() {
        cancelled.write { $0 = true }
    }

    /// Adds a projects folder, such as the one of a process that sets CLAUDE_CONFIG_DIR.
    func add(projects folder: URL) {
        queue.async {
            let root = Self.resolved(folder)
            guard !self.roots.contains(root) else { return }
            self.roots.append(root)
            self.index(root)
            if self.live { self.watchTree(root) }
        }
    }

    /// Reports a session PID's exit as soon as it happens.
    func watch(pid: Int32) {
        queue.async { self.watchExit(pid) }
    }

    // MARK: - Transcripts

    private func index(_ root: URL) {
        let since = options.now().addingTimeInterval(-options.window)
        for (url, _) in Self.recent(in: root, since: since) {
            guard !cancelled.read({ $0 }) else { break }
            guard let file = TranscriptPath(url, under: roots) else { continue }
            read(file)
        }
        offsets.flush()
    }

    /// The transcripts of one projects folder changed since `since`, newest first.
    static func recent(in root: URL, since: Date) -> [(URL, Date)] {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey]
        let list = { (folder: URL) in
            (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        }
        let projects = list(root).filter { (try? $0.resourceValues(forKeys: keys))?.isDirectory == true }
        let files = projects.flatMap { project in
            let sessions = list(project)
            let agents = sessions.flatMap { list($0.appending(path: "subagents")) }
            return sessions + agents
        }
        return files.filter { $0.pathExtension == "jsonl" }
            .compactMap { url in modified(url).map { (url, $0) } }
            .filter { $0.1 >= since }
            .sorted { $0.1 > $1.1 }
    }

    static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// Reads the new lines of one transcript and hands them to the loop.
    private func read(_ file: TranscriptPath) {
        guard let result = TranscriptReader.read(file.path, from: offsets.mark(file.path)) else { return }
        offsets.save(result.mark, for: file.path)
        guard !result.lines.isEmpty else { return }
        let modified = Self.modified(URL(filePath: file.path)) ?? options.now()
        let batch = TranscriptBatch(file: file, lines: result.lines, fromStart: result.fromStart, live: live, modified: modified)
        feed.yield(.transcript(batch))
    }

    private func watchFiles() {
        let claude = Self.resolved(options.paths.claudeFolder)
        let outside = roots.filter { !$0.path.hasPrefix(claude.path + "/") }
        for root in [claude] + outside { watchTree(root) }
    }

    /// FSEvents over a folder tree. A folder that does not exist yet is waited for.
    private func watchTree(_ root: URL) {
        guard FileManager.default.fileExists(atPath: root.path) else { return waitFor(root) }
        guard trees.insert(root.path).inserted else { return }
        streams.append(FileEvents(roots: [root], queue: queue) { [weak self] paths in self?.changed(paths) })
    }

    private func waitFor(_ root: URL) {
        let waiting = FolderWatch(root, queue: queue) { [weak self] in self?.treeAppeared(root) }
        folders.append(waiting)
        waiting.start()
    }

    /// A watched tree that did not exist at start appeared: watch it, and read what it already holds.
    private func treeAppeared(_ root: URL) {
        guard FileManager.default.fileExists(atPath: root.path), !trees.contains(root.path) else { return }
        watchTree(root)
        for projects in roots where projects.path.hasPrefix(root.path) { index(projects) }
    }

    private func changed(_ paths: [String]) {
        var settings = false
        var roster = false
        for path in paths.map({ URL(filePath: $0).standardizedFileURL.path }) {
            settings = settings || path == settingsPath
            roster = roster || path == rosterPath
            guard let file = TranscriptPath(URL(filePath: path), under: roots), active[file.path] == nil,
                  isRecent(file) else { continue }
            activate(file)
            read(file)
        }
        if settings { signals.settings() }
        if roster { signals.roster() }
    }

    /// C4 indexes only files changed within the window. FSEvents can report an older change late.
    private func isRecent(_ file: TranscriptPath) -> Bool {
        let since = options.now().addingTimeInterval(-options.window)
        return (Self.modified(URL(filePath: file.path)) ?? .distantPast) >= since
    }

    /// C4: one kqueue vnode source per active file, on write and extend.
    private func activate(_ file: TranscriptPath) {
        let watch = VnodeWatch(URL(filePath: file.path), queue: queue) { [weak self] event in
            self?.appended(file, event)
        }
        guard let watch else { return }
        active[file.path] = watch
        activeOrder.append(file.path)
        guard activeOrder.count > Self.activeLimit else { return }
        let oldest = activeOrder.removeFirst()
        active.removeValue(forKey: oldest)?.stop()
    }

    /// A deleted or renamed file loses its source. A new file at the same path, such as an atomic rewrite,
    /// gets a new source and is read from 0, because its inode changed.
    private func appended(_ file: TranscriptPath, _ event: DispatchSource.FileSystemEvent) {
        if !event.isDisjoint(with: [.delete, .rename]) {
            active.removeValue(forKey: file.path)?.stop()
            activeOrder.removeAll { $0 == file.path }
            guard FileManager.default.fileExists(atPath: file.path) else { return }
            activate(file)
        }
        read(file)
    }

    // MARK: - Sockets and processes

    private func watchSockets(_ folder: URL) {
        let watch = FolderWatch(folder, queue: queue) { [weak self] in self?.scanSockets() }
        folders.append(watch)
        watch.start()
    }

    private func scanSockets() {
        let found = SocketScan.sockets(in: options.paths.socketFolders)
        let sessions = options.paths.sessionsFolder
        let appeared = found.filter { sockets[$0.key] == nil }.sorted { $0.key < $1.key }
            .map { SocketSighting(pid: $0.key, path: $0.value, file: SessionFile.read(sessions, pid: $0.key)) }
        let gone = sockets.keys.filter { found[$0] == nil }.sorted()
        sockets = found
        guard !appeared.isEmpty || !gone.isEmpty else { return }
        for sighting in appeared { watchExit(sighting.pid) }
        feed.yield(.sockets(SocketChange(appeared: appeared, gone: gone, at: options.now())))
    }

    private func watchExit(_ pid: Int32) {
        guard exits[pid] == nil else { return }
        exits[pid] = ExitWatch(pid, queue: queue) { [weak self] in self?.exited(pid) }
    }

    private func exited(_ pid: Int32) {
        exits.removeValue(forKey: pid)
        sockets.removeValue(forKey: pid)
        feed.yield(.sockets(SocketChange(gone: [pid], at: options.now())))
    }
}
